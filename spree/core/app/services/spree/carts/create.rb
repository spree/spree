module Spree
  module Carts
    class Create
      prepend Spree::ServiceModule::Base

      def call(params: {})
        @params = params.to_h.deep_symbolize_keys

        store = @params.delete(:store)
        return failure(:store_is_required) if store.nil?

        customer = @params.delete(:customer)
        if @params.key?(:user)
          Spree::Deprecation.warn('Passing user: to Spree::Carts::Create is deprecated and will be removed in Spree 6.3. Pass customer: instead.')
          customer ||= @params.delete(:user)
        end

        # Set by the API from the request's Rack environment, never from its body.
        agent = @params.delete(:agent).to_h.slice(*Spree::Purchase::Agent::RACK_ENV_KEYS.keys)

        cart = nil
        failed = nil
        # One transaction, so fields the update refuses leave no empty cart behind.
        ApplicationRecord.transaction(requires_new: true) do
          cart = store.carts.create!(
            customer: customer,
            market: @params.delete(:market) || Spree::Current.market,
            channel: @params.delete(:channel) || Spree::Current.channel,
            currency: @params.delete(:currency) || store.default_currency,
            locale: @params.delete(:locale) || Spree::Current.locale,
            **agent
          )

          # Delegate all attribute/address/item processing to Carts::Update
          if @params.present?
            result = Spree.carts_update_service.call(cart: cart, params: @params)
            if result.failure?
              failed = result
              raise ActiveRecord::Rollback
            end
          end
        end
        return failed if failed

        # Items skipped during creation are reported on the cart, and reload
        # would drop them — same carry-across as Carts::Update#try_advance.
        warnings = cart.warnings
        cart.reload
        cart.warnings |= warnings if warnings.present?

        success(cart)
      rescue ActiveRecord::RecordNotFound
        raise
      rescue StandardError => e
        failure(nil, e.message)
      end
    end
  end
end
