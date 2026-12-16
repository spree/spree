module Spree
  module PaymentMethods
    # Links Spree customers to the cards already saved at a payment method's
    # provider account (docs/plans/6.2-csv-import-presets-and-order-import.md,
    # section 3). The provider sync and the saved-cards import both write
    # through it, so both behave the same.
    #
    # Only provider ids, brand, last digits and expiry are stored. A card is
    # never moved from one customer to another, a card the customer removed is
    # never brought back, and a re-run links new cards and skips the rest.
    class LinkSavedCards
      # What happened to one provider card.
      OUTCOMES = %i[linked already_linked removed other_customer].freeze

      attr_reader :payment_method, :import, :matched_customers_count, :linked_cards_count,
                  :skipped_cards_count, :unmatched_customers_count, :unmatched_customers

      # @param payment_method [Spree::PaymentMethod]
      # @param import [Spree::Imports::SavedCards, nil] recorded on the cards it creates, so it can be reverted
      def initialize(payment_method:, import: nil)
        @payment_method = payment_method
        @import = import
        @matched_customers_count = 0
        @linked_cards_count = 0
        @skipped_cards_count = 0
        @unmatched_customers_count = 0
        @unmatched_customers = []
      end

      # Walks every customer at the provider and links their cards.
      #
      # @param since [Time, nil]
      # @param after [String, nil] the provider customer to resume after
      # @yieldparam provider_customer [Spree::PaymentMethods::ProviderCustomer] after it is linked
      # @return [self]
      def call(since: nil, after: nil)
        payment_method.link_saved_cards(store: payment_method.store, since: since, after: after) do |provider_customer|
          link_customer(provider_customer)
          yield provider_customer if block_given?
        end
        self
      end

      # @param provider_customer [Spree::PaymentMethods::ProviderCustomer]
      # @return [Array<Array(Spree::CreditCard, Symbol)>, nil] each card with its
      #   outcome, in the provider's order; nil when no Spree customer has the email
      def link_customer(provider_customer)
        customer = find_customer(provider_customer.email)
        return record_unmatched(provider_customer, :no_customer) if customer.nil?

        Spree::CreditCard.transaction do
          # Serializes runs and import rows linking the same customer, so none
          # creates a card or gateway customer another has just created. The
          # checks read the locked row, so an email changed meanwhile counts.
          customer.lock!
          next record_unmatched(provider_customer, :no_customer) unless customer.email.to_s.strip.casecmp?(provider_customer.email.to_s.strip)
          next record_unmatched(provider_customer, :unverified_account) unless owns_email?(customer)

          @matched_customers_count += 1
          gateway_customer = find_or_create_gateway_customer(customer, provider_customer)
          provider_customer.cards.map do |provider_card|
            # The provider's default never replaces a default the customer already chose.
            default = provider_card.payment_profile_id == provider_customer.default_payment_profile_id &&
                      !customer.credit_cards.exists?(default: true)
            card, outcome = link_card(customer, gateway_customer, provider_card, default: default)
            outcome == :linked ? @linked_cards_count += 1 : @skipped_cards_count += 1
            [card, outcome]
          end
        end
      end

      private

      def find_customer(email)
        email = email.to_s.strip.downcase
        return if email.blank?

        Spree.customer_class.where(Spree.customer_class.arel_table[:email].lower.eq(email)).first
      end

      # Spree does not confirm the email a shopper signs up with, or changes
      # to, so an account with a provider customer's email may belong to
      # someone else. Cards go only to an account no shopper set up: created
      # by staff with no password, or by a customers import, whose random
      # password its owner can only replace through the emailed reset link.
      def owns_email?(customer)
        return true if customer.try(:password_digest).blank? && customer.try(:encrypted_password).blank?

        created_by_customers_import?(customer)
      end

      # The customers import stamps only the accounts it created, never one it
      # matched by email. The account must also still have the import's
      # email: a changed email was never confirmed.
      def created_by_customers_import?(customer)
        import_id = customer.try(:import_id)
        return false if import_id.blank?

        Spree::ImportRow.includes(import: :mappings).
          where(import_id: import_id, item_id: customer.id, item_type: [customer.class.name, customer.class.base_class.name]).
          any? { |row| row.attribute_by_schema_field('email').to_s.strip.casecmp?(customer.email.to_s.strip) }
      end

      def record_unmatched(provider_customer, reason)
        @unmatched_customers_count += 1
        if @unmatched_customers.size < Spree::SavedCardSync::UNMATCHED_CUSTOMERS_LIMIT
          @unmatched_customers << {
            'email' => provider_customer.email.presence,
            'profile_id' => provider_customer.profile_id,
            'reason' => reason.to_s
          }
        end
        nil
      end

      # A customer already linked to another provider customer keeps that
      # link: their cards carry their own provider customer id, which is what
      # a charge uses.
      def find_or_create_gateway_customer(customer, provider_customer)
        payment_method.gateway_customers.find_by(customer: customer) ||
          payment_method.gateway_customers.create!(customer: customer, profile_id: provider_customer.profile_id)
      end

      def link_card(customer, gateway_customer, provider_card, default:)
        existing = Spree::CreditCard.with_deleted.
                   find_by(payment_method_id: payment_method.id, gateway_payment_profile_id: provider_card.payment_profile_id)
        return [nil, :other_customer] if existing && existing.customer_id != customer.id
        return [nil, :removed] if existing&.deleted?
        return [existing, :already_linked] if existing

        duplicate = same_physical_card(customer, provider_card)
        return [nil, :removed] if duplicate&.deleted?
        return [duplicate, :already_linked] if duplicate

        card = Spree::CreditCard.create!(
          customer: customer,
          payment_method: payment_method,
          gateway_customer: (gateway_customer if gateway_customer.profile_id == provider_card.customer_profile_id),
          gateway_customer_profile_id: provider_card.customer_profile_id,
          gateway_payment_profile_id: provider_card.payment_profile_id,
          brand: provider_card.brand,
          last_digits: provider_card.last_digits,
          month: provider_card.month,
          year: provider_card.year,
          name: provider_card.name,
          fingerprint: provider_card.fingerprint,
          default: default,
          imported: true,
          import_id: import&.id
        )
        [card, :linked]
      end

      # The provider can hold one physical card twice, under two ids. A copy
      # the customer removed counts too, so it is not brought back.
      def same_physical_card(customer, provider_card)
        return if provider_card.fingerprint.blank?

        cards = Spree::CreditCard.with_deleted.where(customer_id: customer.id, payment_method_id: payment_method.id).
                by_fingerprint(provider_card.fingerprint, provider_card.month, provider_card.year)
        cards.find_by(deleted_at: nil) || cards.first
      end
    end
  end
end
