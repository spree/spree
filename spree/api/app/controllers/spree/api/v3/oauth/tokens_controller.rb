module Spree
  module Api
    module V3
      module Oauth
        # Doorkeeper's token endpoints, for staff. A customer's code or token is
        # handled through the store's storefront, at
        # {Store::Oauth::TokensController}, and is unknown here.
        class TokensController < ::Doorkeeper::TokensController
          before_action :refuse_customer_credential, only: :create

          private

          def refuse_customer_credential
            credential = Spree::Api::Oauth.presented_credential(params)
            raise Spree::Api::Oauth.invalid_grant if Spree::Api::Oauth.customer_credential?(credential)
          end

          # What revocation and introspection act on.
          def revocable_token
            found = super
            found unless Spree::Api::Oauth.customer_credential?(found&.token)
          end

          # A refresh leaves the token it replaced live until the new one is
          # used, so that one ends too.
          def revoke_token
            token.revoke_previous_refresh_token!
            super
          end
        end
      end
    end
  end
end
