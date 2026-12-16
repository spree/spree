module SpreeStripe
  class Gateway < ::Spree::Gateway
    # Links Spree customers to the cards already saved in this gateway's
    # Stripe account (docs/plans/6.2-csv-import-presets-and-order-import.md,
    # section 3), as after a move from another platform on the same account.
    #
    # Every call uses this gateway's own secret key, so only this account's
    # customers and cards can be read or confirmed.
    module SavedCards
      PAGE_SIZE = 100
      RATE_LIMIT_RETRIES = 5
      # Stripe ids are letters, digits and underscores (`cus_…`, `pm_…`, `card_…`).
      STRIPE_ID = /\A[a-zA-Z0-9_]+\z/

      def supports_saved_card_linking?
        true
      end

      def supports_saved_card_verification?
        true
      end

      # Lists the account's customers a page at a time, newest first, each
      # with their saved cards. A rate-limited request waits and is retried.
      #
      # @see Spree::PaymentMethod#link_saved_cards
      def link_saved_cards(since: nil, after: nil, **)
        params = { limit: PAGE_SIZE }
        params[:created] = { gte: since.to_i } if since
        params[:starting_after] = after if after.present?

        loop do
          page = stripe_call { |opts| Stripe::Customer.list(params, opts) }
          page.data.each { |customer| yield provider_customer(customer) }
          break unless page.has_more && page.data.any?

          params[:starting_after] = page.data.last.id
        end
      end

      # Confirms the card is a card of that customer in this account. Stripe
      # answers "not found" for an id from another account.
      #
      # @see Spree::PaymentMethod#verify_saved_card
      def verify_saved_card(customer_profile_id:, payment_profile_id:)
        return unless customer_profile_id.to_s.match?(STRIPE_ID) && payment_profile_id.to_s.match?(STRIPE_ID)

        payment_method = stripe_call { |opts| Stripe::PaymentMethod.retrieve(payment_profile_id, opts) }
        return unless payment_method.type == 'card' && stripe_id(payment_method.customer) == customer_profile_id

        customer = stripe_call { |opts| Stripe::Customer.retrieve(customer_profile_id, opts) }
        return if customer.try(:deleted)

        provider_card(payment_method, customer)
      rescue Spree::Core::GatewayError => e
        raise unless e.cause.is_a?(Stripe::InvalidRequestError) && e.cause.http_status == 404

        nil
      end

      private

      def provider_customer(customer)
        default = stripe_id(customer.try(:invoice_settings).try(:default_payment_method)) || stripe_id(customer.try(:default_source))

        Spree::PaymentMethods::ProviderCustomer.new(
          profile_id: customer.id,
          email: customer.email,
          created_at: stripe_time(customer),
          default_payment_profile_id: default,
          cards: customer_cards(customer).map { |payment_method| provider_card(payment_method, customer) }
        )
      end

      def customer_cards(customer)
        params = { customer: customer.id, type: 'card', limit: PAGE_SIZE }
        cards = []
        loop do
          page = stripe_call { |opts| Stripe::PaymentMethod.list(params, opts) }
          cards.concat(page.data)
          break unless page.has_more && page.data.any?

          params[:starting_after] = page.data.last.id
        end
        cards
      end

      def provider_card(payment_method, customer)
        card = payment_method.card

        Spree::PaymentMethods::ProviderCard.new(
          payment_profile_id: payment_method.id,
          customer_profile_id: customer.id,
          customer_email: customer.email,
          customer_created_at: stripe_time(customer),
          brand: card.brand,
          last_digits: card.last4,
          month: card.exp_month,
          year: card.exp_year,
          name: payment_method.try(:billing_details).try(:name),
          fingerprint: card.fingerprint
        )
      end

      def stripe_time(object)
        Time.zone.at(object.created) if object.try(:created)
      end

      # An expandable Stripe field is an id or the expanded object.
      def stripe_id(value)
        value.is_a?(String) ? value.presence : value.try(:id)
      end

      # Stripe's own message reaches the merchant, as a gateway error.
      def stripe_call(&block)
        attempts = 0
        begin
          protect_from_error { send_request(&block) }
        rescue Spree::Core::GatewayError => e
          raise unless e.cause.is_a?(Stripe::RateLimitError) && attempts < RATE_LIMIT_RETRIES

          attempts += 1
          wait_for_rate_limit(attempts)
          retry
        end
      end

      def wait_for_rate_limit(attempt)
        sleep(2**attempt)
      end
    end
  end
end
