require 'spree/api/sdk_schema_file'

module Spree
  module Api
    # Exports the event catalog ({Spree::Events.catalog}): every webhook event
    # and the SDK type of the record it carries. The typed event map
    # `@spree/sdk/webhooks` exports and the matching Zod schemas are written
    # from it, so a webhook consumer's `event.name` check narrows `event.data`.
    class WebhookEventTypes
      include SdkSchemaFile

      PATH = 'packages/sdk-core/schemas/webhook-events.json'.freeze
      BACK_OFFICE_SERIALIZER = /\ASpree::Api::V3::\w+::/

      # @param catalog [Spree::Events::Catalog]
      def initialize(catalog = Spree::Events.catalog)
        @catalog = catalog
      end

      # @return [Array<Hash>] every event; one whose record has no Store serializer has no `payload`
      def data
        catalog.webhook_events.map do |entry|
          {
            name: entry.name,
            payload: payload_type_name(entry),
            credential: entry.credential? || nil,
            deprecated_alias_of: entry.deprecated_alias_of
          }.compact
        end
      end

      private

      attr_reader :catalog

      # Named the way the Store SDK's type writer names it. A back-office shape
      # stays behind the Admin API even when a Store-level class inherits it
      # (docs/plans/6.0-typed-webhook-events.md).
      def payload_type_name(entry)
        serializer = entry.payload_serializer
        return unless serializer

        back_office = serializer.ancestors.grep(Class).any? { |ancestor| ancestor.name.to_s.match?(BACK_OFFICE_SERIALIZER) }
        if back_office || store_writer.reject_class.call(serializer: serializer)
          raise ArgumentError, "#{entry.name} is built by #{serializer.name}, which is not a Store API serializer"
        end

        store_writer.serializer_name_mapper.call(serializer)
      end

      def store_writer
        Typelizer.configuration.writers.fetch(:store)
      end
    end
  end
end
