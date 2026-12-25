module Spree
  module Api
    module V3
      module Oauth
        # RFC 9728 Protected Resource Metadata — the one discovery document
        # Doorkeeper does not ship (it serves RFC 8414 authorization-server
        # metadata itself).
        #
        # A client reads this to learn which authorization server guards a
        # resource. It is deliberately unauthenticated: a client has no
        # credential at the point it asks. The store's documents are the
        # exception. Only the storefront reads them, to serve as its own, and
        # the storefront's publishable key says which store it is.
        class MetadataController < ActionController::API
          include Spree::Api::V3::ErrorHandler
          include Spree::Api::V3::ApiKeyAuthentication

          # A public discovery document, read before any credential exists.
          # The module has to be included because `ActionController::API`
          # carries none of it; `:exception` is free here because the only
          # action is a GET, which forgery protection never applies to.
          include ActionController::RequestForgeryProtection
          protect_from_forgery with: :exception

          before_action :authenticate_api_key!, :use_store_of_key, if: :store?

          # The `resource` value must equal the URL the client was pointed at,
          # path and all, or a consumer client refuses to continue. It names
          # an address this installation answers on, the request's own only
          # when it is one, so a client pointed anywhere else stops here. The
          # store's names the storefront, which serves this document as its own.
          def show
            resource = Spree::Api::Oauth.resource_identifier(params[:resource_key], request.base_url)
            return head :not_found if resource.blank? || issuer.blank?

            document = Spree::OauthProtectedResource.new(
              resource: resource,
              authorization_servers: [issuer],
              # Exactly what the authorization server will accept.
              #
              # The spec tells a client with no scope challenge to request
              # everything advertised here, and Doorkeeper refuses a request
              # naming a scope it does not know — so advertising one more
              # than it accepts turns every connection into "The requested
              # scope is invalid".
              scopes_supported: store? ? Spree::Api::Oauth::UCP_SCOPES : Spree::Api::Oauth.staff_scope_keys,
              resource_documentation: "https://spreecommerce.org/docs/developer/mcp/#{store? ? 'store' : 'overview'}"
            )

            render json: Spree.api.admin_oauth_protected_resource_serializer.new(document).to_h
          end

          # RFC 8414 metadata of the store's authorization server: the
          # storefront, which serves this document as its own.
          def authorization_server
            store_issuer = Spree::Api::Oauth.store_issuer(Spree::Current.store)
            return head :not_found if store_issuer.blank?

            render json: Spree::Api::Oauth::StoreServerMetadata.new(store_issuer).body
          end

          private

          def store?
            action_name == 'authorization_server' || params[:resource_key] == 'store'
          end

          def use_store_of_key
            Spree::Current.store = current_api_key.store
          end

          # The issuer the authorization server's own metadata names and every
          # authorization response carries. Without one, the origin this
          # installation answers on, never a host that only the request names.
          # A store's issuer is its storefront.
          def issuer
            return Spree::Api::Oauth.store_issuer(Spree::Current.store) if store?

            ::Doorkeeper.config.issuer.presence || Spree::Api::Oauth.answering_origin(request.base_url)
          end
        end
      end
    end
  end
end
