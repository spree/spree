module Spree
  module Api
    module V3
      module Oauth
        # Doorkeeper's description of the token a request carries, for staff
        # tokens only, like {TokensController}.
        class TokenInfoController < ::Doorkeeper::TokenInfoController
          private

          def doorkeeper_token
            token = super
            token unless Spree::Api::Oauth.customer_credential?(token)
          end
        end
      end
    end
  end
end
