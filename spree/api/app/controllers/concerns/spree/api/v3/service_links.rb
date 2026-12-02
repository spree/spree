module Spree
  module Api
    module V3
      # Points every response at the API's own description (RFC 8631), so a
      # client that reached the API without its docs can find them.
      module ServiceLinks
        extend ActiveSupport::Concern

        DOCS_URL = 'https://spreecommerce.org/docs/api-reference'.freeze
        AGENT_DOCS_URL = 'https://spreecommerce.org/docs/llms.txt'.freeze

        included do
          # Before everything else, so a response refused by authentication or
          # an error handler carries the links too.
          prepend_before_action :set_service_links
        end

        private

        def set_service_links
          api = described_api
          return unless Spree::Api::ReferenceDocument::APIS.include?(api)

          links = [
            "<#{openapi_url(api)}>; rel=\"service-desc\"; type=\"application/yaml\"",
            "<#{DOCS_URL}>; rel=\"service-doc\"; type=\"text/html\""
          ]
          response.headers['Link'] = [response.headers['Link'].presence, *links].compact.join(', ')
        end

        # `store`, `admin` or `seller`, from the controller's namespace.
        def described_api
          controller_path.split('/')[3]
        end

        def openapi_url(api)
          public_send("api_v3_#{api}_openapi_url")
        end
      end
    end
  end
end
