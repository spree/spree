module Spree
  module Api
    module V3
      module Oauth
        # Doorkeeper's token endpoint, for staff. A customer's code or refresh
        # token is exchanged through the store's storefront, at
        # {Store::Oauth::TokensController}.
        class TokensController < ::Doorkeeper::TokensController
          before_action :refuse_customer_credential, only: :create

          private

          def refuse_customer_credential
            return unless Spree::Api::Oauth.customer_credential?(Spree::Api::Oauth.presented_credential(params))

            handle_token_exception(Spree::Api::Oauth.invalid_grant)
          end
        end
      end
    end
  end
end
