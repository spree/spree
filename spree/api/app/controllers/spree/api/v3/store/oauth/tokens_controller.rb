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

            before_action :enforce_content_type, if: -> { ::Doorkeeper.config.enforce_content_type }

            rescue_from(::Doorkeeper::Errors::DoorkeeperError) { |error| handle_token_exception(error) }

            # POST /api/v3/store/oauth/token
            def create
              credential = Spree::Api::Oauth.presented_credential(params)
              raise Spree::Api::Oauth.invalid_grant if credential && !for_this_store?(credential)

              answer = issue_token
              headers.merge!(answer.headers)
              challenge_basic_client if answer.body[:error] == :invalid_client && basic_credentials?
              render json: answer.body, status: answer.status
            end

            # POST /api/v3/store/oauth/revoke
            #
            # An unknown token is answered as a revoked one: either way it
            # opens nothing.
            def revoke
              return render_client_error(:invalid_client) unless server.client

              token = revocable_token
              return render_client_error(:unauthorized_client) if token && token.application_id != server.client.id

              token&.revoke
              render json: {}
            end

            private

            # With the hooks a host app may have set, as Doorkeeper's own
            # endpoint calls them.
            def issue_token
              ::Doorkeeper.config.before_successful_authorization.call(self, nil)
              answer = server.token_request(params[:grant_type]).authorize
              return answer if answer.is_a?(::Doorkeeper::OAuth::ErrorResponse)

              ::Doorkeeper.config.after_successful_authorization.call(self, ::Doorkeeper::OAuth::Hooks::Context.new(auth: answer))
              answer
            end

            def for_this_store?(credential)
              credential.store == current_store && Spree::Api::Oauth.audience_matches?(credential, :store)
            end

            # Not held to the storefront's current address: a token issued
            # before the address changed must end too, or it would open the
            # account again once the address is back.
            def revocable_token
              value = string_param(:token).to_s
              token = Spree::OauthAccessToken.by_token(value) || Spree::OauthAccessToken.by_refresh_token(value)
              token if token && token.store == current_store && Spree::Api::Oauth.customer_credential?(token)
            end

            # The statuses Doorkeeper's own endpoint answers with.
            def render_client_error(name)
              challenged = name == :invalid_client && basic_credentials?
              challenge_basic_client if challenged
              render json: ::Doorkeeper::OAuth::ErrorResponse.new(name: name).body, status: challenged ? :unauthorized : :bad_request
            end

            def basic_credentials?
              ActionController::HttpAuthentication::Basic.has_basic_credentials?(request)
            end

            # RFC 6749 §5.2 asks for it when a client fails HTTP Basic.
            def challenge_basic_client
              headers['WWW-Authenticate'] = %(Basic realm="#{::Doorkeeper.config.realm}")
            end
          end
        end
      end
    end
  end
end
