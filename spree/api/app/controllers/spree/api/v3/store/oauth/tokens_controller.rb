module Spree
  module Api
    module V3
      module Store
        module Oauth
          # The token endpoint of a store's authorization server, which is its
          # storefront. The storefront hands on what the agent sent, with its
          # publishable key, and gives the agent the answer unchanged, so
          # answers and errors take the form OAuth defines (RFC 6749, 7009).
          class TokensController < Store::BaseController
            include ::Doorkeeper::Helpers::Controller

            # The agent asks, with no signed-in customer.
            allow_guest_storefront_access!

            # The answer holds the token itself, which is never kept.
            skip_around_action :check_idempotency, raise: false
            skip_before_action :replay_idempotent_response, raise: false

            rescue_from(::Doorkeeper::Errors::DoorkeeperError) { |error| handle_token_exception(error) }

            # POST /api/v3/store/oauth/token
            def create
              credential = Spree::Api::Oauth.presented_credential(params)
              raise Spree::Api::Oauth.invalid_grant if credential && !for_this_store?(credential)

              answer = server.token_request(params[:grant_type]).authorize
              headers.merge!(answer.headers)
              render json: answer.body, status: answer.status
            end

            # POST /api/v3/store/oauth/revoke
            #
            # An unknown token is answered as a revoked one: either way it
            # opens nothing.
            def revoke
              return render_unauthorized_client unless server.client

              token = revocable_token
              return render_unauthorized_client if token && token.application_id != server.client.id

              token&.revoke
              render json: {}
            end

            private

            def for_this_store?(credential)
              credential.store == current_store && Spree::Api::Oauth.audience_matches?(credential, :store)
            end

            def revocable_token
              value = string_param(:token).to_s
              token = Spree::OauthAccessToken.by_token(value) || Spree::OauthAccessToken.by_refresh_token(value)
              token if token && for_this_store?(token)
            end

            def render_unauthorized_client
              render json: { error: 'unauthorized_client', error_description: I18n.t('doorkeeper.errors.messages.revoke.unauthorized') },
                     status: :forbidden
            end
          end
        end
      end
    end
  end
end
