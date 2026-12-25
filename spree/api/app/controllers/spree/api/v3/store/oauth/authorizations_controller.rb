module Spree
  module Api
    module V3
      module Store
        module Oauth
          # The consent step for a customer, as JSON for the storefront's
          # `/account/authorize` page: `show` describes what a shopping agent
          # asks for, `create` approves it and `destroy` denies it.
          #
          # Works under the customer's own session only. An agent's grant
          # cannot approve another agent.
          class AuthorizationsController < Store::BaseController
            NO_STOREFRONT = 'This store cannot connect applications to customer accounts until its storefront URL is set.'.freeze

            include Spree::Api::V3::OauthConsent

            prepend_before_action :require_authentication!

            # Opening the page can make the server fetch the client's metadata
            # document, and anyone can register an account.
            rate_limit to: Spree::Api::Config[:rate_limit_refresh],
                       within: Spree::Api::Config[:rate_limit_window].seconds,
                       store: Rails.cache,
                       by: :client_ip,
                       with: -> { render_rate_limited(limit: Spree::Api::Config[:rate_limit_refresh]) }
            rate_limit_per_server_key 'oauth_consent'

            before_action :require_client_of_this_store!
            before_action :require_store_resource!, except: :destroy
            before_action :require_known_scope!, except: :destroy
            before_action :load_pre_authorization

            request_params 'OauthAuthorizationParams', action: :create do |body|
              body.attribute :client_id, :string, required: true, description: "The application's client id."
              body.attribute :redirect_uri, :string, required: true, description: 'Must match what the application registered.'
              body.attribute :response_type, :string, required: true, description: 'Always `code`.'
              body.attribute :scope, :string, description: 'Space-delimited scopes, such as `dev.ucp.shopping.order:read`.'
              body.attribute :state, :string
              body.attribute :code_challenge, :string, description: 'PKCE challenge. Required: these clients are public.'
              body.attribute :code_challenge_method, :string, description: 'Always `S256`.'
              body.attribute :resource, :string, description: "RFC 8707: the storefront's `/mcp` address."
            end

            # GET /api/v3/store/oauth/authorize
            def show
              request = Spree::OauthConsentRequest.new(
                client_name: client_name,
                scopes: granted_scopes,
                resource: store_resource,
                redirect_uri: @pre_auth.redirect_uri
              )

              render json: Spree.api.oauth_consent_request_serializer.new(request).to_h
            end

            # POST /api/v3/store/oauth/authorize
            def create
              approve_authorization
            end

            private

            # The storefront is the server this client is connecting to.
            def code_request_for(pre_auth)
              Spree::Api::Oauth::StoreCodeRequest.new(pre_auth, current_actor, issuer: Spree::Api::Oauth.store_issuer(current_store))
            end

            def redirect_serializer
              Spree.api.oauth_redirect_serializer
            end

            # Read under the lock on the customer's row: the password may have
            # changed, or the account been erased, since the request signed in.
            def credential_still_live?
              jwt_for_current_password? && !current_user.try(:anonymized?)
            end

            # A customer holds every one of these scopes over their own
            # account, so nothing is narrowed. Staff permissions are dropped:
            # they are not a customer's to give, and a client may ask for
            # every scope the server lists.
            def granted_scopes
              params[:scope].to_s.split & Spree::Api::Oauth::UCP_SCOPES
            end

            def require_known_scope!
              return if granted_scopes.any?

              render_error(
                code: ErrorHandler::ERROR_CODES[:resource_invalid],
                message: 'This application asked for no access to a customer account.',
                status: :unprocessable_content
              )
            end

            # The grant always opens this store, whatever the request names. A
            # request naming another address is refused: its client was pointed
            # at a server that would receive the token and replay it here.
            def require_store_resource!
              return if store_resource && requested_indicators.all? { |indicator| Spree::Api::Oauth.store_address_of(indicator) == store_resource }

              render_error(
                code: ErrorHandler::ERROR_CODES[:resource_invalid],
                message: store_resource ? 'This application asked for access to an address this store does not serve.' : NO_STOREFRONT,
                status: :unprocessable_content
              )
            end

            # @return [String, nil] nil while the store has no storefront URL
            def store_resource
              Spree::Api::Oauth.store_address(current_store)
            end

            def pre_authorization_params
              params.permit(
                :client_id, :redirect_uri, :response_type, :state,
                :code_challenge, :code_challenge_method, :response_mode
              ).to_h.symbolize_keys.
                merge(scope: granted_scopes.join(' '), resource: store_resource, store_id: current_store.id)
            end
          end
        end
      end
    end
  end
end
