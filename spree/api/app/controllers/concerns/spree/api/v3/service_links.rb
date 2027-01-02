module Spree
  module Api
    module V3
      # Points every response at the API's own description (RFC 8631), so a
      # client that reached the API without its docs can find them.
      module ServiceLinks
        extend ActiveSupport::Concern

        DOCS_URL = 'https://spreecommerce.org/docs/api-reference'.freeze
        AGENT_DOCS_URL = 'https://spreecommerce.org/docs/llms.txt'.freeze

        private

        # Before callbacks run, so a response that a callback refuses
        # (authentication, the seller header, rate limiting) carries the links
        # too, whatever order the callbacks were declared in.
        def process_action(*)
          set_service_links
          super
        end

        def set_service_links
          api = described_api
          return unless Spree::Api::ReferenceDocument::APIS.include?(api)

          links = [
            "<#{openapi_path(api)}>; rel=\"service-desc\"; type=\"application/yaml\"",
            "<#{DOCS_URL}>; rel=\"service-doc\"; type=\"text/html\""
          ]
          response.headers['Link'] = [response.headers['Link'].presence, *links].compact.join(', ')
        end

        # `store`, `admin` or `seller`, from the controller's namespace.
        def described_api
          controller_path.split('/')[3]
        end

        # A path, not a URL: the request's Host header is the caller's to
        # choose, and a shared cache could hand a forged origin to everyone.
        # A client resolves the path against the URL it requested.
        def openapi_path(api)
          public_send("api_v3_#{api}_openapi_path")
        end
      end
    end
  end
end
