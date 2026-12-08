module Spree
  module Api
    module V3
      # Tells a client that reached the API what it is and where its
      # documentation lives. Unauthenticated, and never reads the database:
      # the answer is the same for every store, and names no Spree version.
      class DiscoveryController < ActionController::API
        # `ActionController::API` carries no forgery protection, so the module
        # has to be included; `:exception` is free here because every action
        # is a GET, which forgery protection never applies to.
        include ActionController::RequestForgeryProtection

        protect_from_forgery with: :exception

        include Spree::Api::V3::ErrorHandler
        include Spree::Api::V3::SecurityHeaders
        include Spree::Api::V3::ServiceLinks

        AUTHENTICATION = {
          'store' => 'Send a publishable API key (pk_...) in the X-Spree-Api-Key header, ' \
                     'and a signed-in customer\'s token as Authorization: Bearer <token>.',
          'admin' => 'Send a secret API key (sk_...) in the X-Spree-Api-Key header, or an admin user\'s token as Authorization: Bearer <token>.',
          'seller' => 'Send a seller user\'s token as Authorization: Bearer <token>, and the seller to act as in the X-Spree-Seller-Id header.'
        }.freeze

        DESCRIPTIONS = {
          'store' => 'The customer-facing API for storefronts: catalog, carts, checkout and customer accounts.',
          'admin' => 'The back-office API for managing products, orders, customers and store settings.',
          'seller' => 'The API for marketplace sellers managing their own products, orders and payouts.'
        }.freeze

        before_action -> { expires_in 1.hour, public: true }, except: :openapi

        def index
          render json: {
            name: 'Spree Commerce API',
            version: 'v3',
            description: 'The REST APIs of this Spree Commerce server.',
            apis: Spree::Api::ReferenceDocument::APIS.map { |api| api_summary(api) },
            links: docs_links
          }
        end

        def show
          render json: api_summary(described_api).merge(
            version: 'v3',
            authentication: AUTHENTICATION[described_api],
            links: { openapi: openapi_path(described_api) }.merge(docs_links)
          )
        end

        def openapi
          document = Spree::Api::ReferenceDocument.read(described_api)
          if document.nil?
            return render_error(code: ERROR_CODES[:record_not_found],
                                message: I18n.t('spree.api.record_not_found', model: 'OpenAPI document'),
                                status: :not_found)
          end

          expires_in 1.hour, public: true
          send_data document.body, type: 'application/yaml', disposition: :inline if stale?(etag: document.digest, public: true)
        end

        private

        def described_api
          params[:api]
        end

        def api_summary(api)
          {
            name: "#{api.capitalize} API",
            description: DESCRIPTIONS[api],
            path: public_send("api_v3_#{api}_index_path")
          }
        end

        def docs_links
          { docs: DOCS_URL, agent_docs: AGENT_DOCS_URL }
        end
      end
    end
  end
end
