module Spree
  module Imports
    module RowProcessors
      # Links one card from a saved-cards file, after the provider confirms it.
      #
      # The provider is asked whether the card belongs to that customer in the
      # import's payment method account, and the customer's email there must be
      # the row's email. Brand, last digits and expiry are taken from the
      # provider's answer; values the row states only have to agree with it.
      class SavedCard < Base
        BRAND_ALIASES = {
          'master' => 'mastercard', 'americanexpress' => 'amex', 'dinersclub' => 'diners'
        }.freeze

        # @return [Spree::CreditCard]
        def process!
          payment_method = cached_lookup(:saved_cards_payment_method) { import.payment_method }
          raise ArgumentError, I18n.t('spree.saved_cards_import.no_payment_method') unless payment_method&.supports_saved_card_verification?

          check_removed_values!
          email = value('email').downcase
          customer_profile_id = value('customer_profile_id')
          payment_profile_id = value('payment_profile_id')
          card = verified_card(payment_method, customer_profile_id, payment_profile_id, email)
          check_stated_details!(card)

          link(payment_method, card)
        end

        private

        # The import replaced values that could not be stored: see `Spree::Imports::SavedCards#row_data`.
        def check_removed_values!
          values = attributes.values.map(&:to_s)
          raise ArgumentError, I18n.t('spree.saved_cards_import.card_number_removed') if values.include?(Spree::Imports::SavedCards::REDACTED)

          invalid = attributes.select { |_field, text| text.to_s == Spree::Imports::SavedCards::INVALID }.keys
          raise ArgumentError, I18n.t('spree.saved_cards_import.invalid_format', fields: invalid.join(', ')) if invalid.any?
        end

        def value(field)
          text = attributes[field].to_s.strip
          raise ArgumentError, I18n.t('spree.saved_cards_import.field_required', field: field) if text.blank?

          text
        end

        def verified_card(payment_method, customer_profile_id, payment_profile_id, email)
          card = payment_method.verify_saved_card(customer_profile_id: customer_profile_id, payment_profile_id: payment_profile_id)
          raise ArgumentError, I18n.t('spree.saved_cards_import.not_confirmed') if card.nil? || card.customer_profile_id != customer_profile_id
          raise ArgumentError, I18n.t('spree.saved_cards_import.email_mismatch') unless card.customer_email.to_s.strip.casecmp?(email)

          card
        end

        def check_stated_details!(card)
          mismatched = []
          mismatched << 'brand' if stated?('brand') && normalized_brand(attributes['brand']) != normalized_brand(card.brand)
          mismatched << 'last_digits' if stated?('last_digits') && attributes['last_digits'].to_s.strip != card.last_digits.to_s
          mismatched << 'month' if stated?('month') && attributes['month'].to_s.strip.to_i != card.month.to_i
          mismatched << 'year' if stated?('year') && normalized_year(attributes['year']) != card.year.to_i
          return if mismatched.empty?

          raise ArgumentError, I18n.t('spree.saved_cards_import.details_mismatch', fields: mismatched.join(', '))
        end

        def link(payment_method, card)
          provider_customer = Spree::PaymentMethods::ProviderCustomer.new(
            profile_id: card.customer_profile_id,
            email: card.customer_email,
            created_at: card.customer_created_at,
            default_payment_profile_id: (card.payment_profile_id if default?),
            cards: [card]
          )
          service = Spree::PaymentMethods::LinkSavedCards.new(payment_method: payment_method, import: import)
          result = service.link_customer(provider_customer)
          raise ArgumentError, I18n.t("spree.saved_cards_import.#{service.unmatched_customers.last['reason']}") if result.nil?

          linked_card, outcome = result.first
          raise ArgumentError, I18n.t("spree.saved_cards_import.#{outcome}") if linked_card.nil?

          linked_card
        end

        def stated?(field)
          attributes[field].to_s.strip.present?
        end

        def default?
          attributes['default'].to_s.strip.downcase.in?(%w[true yes 1 y])
        end

        def normalized_brand(brand)
          key = brand.to_s.downcase.gsub(/[^a-z]/, '')
          BRAND_ALIASES.fetch(key, key)
        end

        def normalized_year(year)
          number = year.to_s.strip.to_i
          number < 100 ? 2000 + number : number
        end
      end
    end
  end
end
