require 'digest'

module Spree
  module Api
    # The generated OpenAPI document of each API, as this server serves it.
    module ReferenceDocument
      APIS = %w[store admin seller].freeze

      Document = Data.define(:body, :digest)

      class << self
        # `docs/api-reference/` in a source checkout, or the copy the release
        # packs into the gem. Resolved lazily: the engine class does not exist
        # yet while this file loads.
        #
        # @param api [String] one of APIS
        # @return [Pathname]
        def path(api)
          source = Spree::Api::Engine.root.join('..', '..', 'docs', 'api-reference', "#{api}.yaml")
          source.exist? ? source : Spree::Api::Engine.root.join('openapi', "#{api}.yaml")
        end

        # The document's text, read once: the Admin one is several megabytes.
        #
        # @param api [String] one of APIS
        # @return [Document, nil] nil when the file is missing
        def read(api)
          return unless APIS.include?(api)

          cache.compute_if_absent(api) do
            file = path(api)
            next unless file.exist?

            body = file.read
            Document.new(body: body, digest: Digest::SHA256.hexdigest(body))
          end
        end

        # Forgets what was read, so the next reader reads the files again.
        #
        # @return [void]
        def reset!
          @cache = nil
        end

        private

        def cache
          @cache ||= Concurrent::Map.new
        end
      end
    end
  end
end
