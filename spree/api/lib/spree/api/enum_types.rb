require 'spree/api/sdk_schema_file'

module Spree
  module Api
    # Exports every value list the serializers name (`enum_type_name:`, see
    # {Typelizer::OpenEnums}), from which `@spree/core` gets each list's values
    # and type, once. Each SDK's `Enums.ts` re-exports the type from there
    # instead of carrying its own copy, and the dashboards read the values
    # instead of repeating them by hand.
    class EnumTypes
      include SdkSchemaFile

      class ConflictError < StandardError; end

      PATH = 'packages/sdk-core/schemas/enums.json'.freeze

      # @param properties [Array<Typelizer::Property>] every named enum property, across all serializers
      def initialize(properties = self.class.serializer_properties)
        @properties = properties
      end

      # Walks every property rather than Typelizer's own `enum_types`, which
      # keeps one property per name within a serializer and so would hide two
      # attributes of one serializer that disagree.
      #
      # Typelizer's default writer is left out: Spree writes nothing with it,
      # and it takes every serializer class, an unnamed one from a spec included.
      #
      # @return [Array<Typelizer::Property>] the named enum properties of every serializer Spree's writers emit
      def self.serializer_properties
        writers = Typelizer.configuration.writers.keys - [Typelizer::Configuration::DEFAULT_WRITER_NAME]
        writers.flat_map { |writer_name| Typelizer.interfaces(writer_name: writer_name) }.
          flat_map { |interface| named_properties(interface.properties + interface.trait_interfaces.flat_map(&:properties)) }
      end

      # @param properties [Array<Typelizer::Property>]
      # @return [Array<Typelizer::Property>] those carrying a named list, nested and inline ones included
      def self.named_properties(properties)
        properties.flat_map do |property|
          # Nested attributes are an inline shape (Typelizer 0.13+); an
          # inline association is an inline interface.
          nested = []
          nested += property.type.properties if property.type.is_a?(Typelizer::Shape)
          nested += property.type.properties if property.type.is_a?(Typelizer::Interface) && property.type.inline?

          [property, *named_properties(nested)]
        end.select { |property| property.enum && property.enum_type_name }
      end

      # @return [Hash{String => Array<String>}] built-in values keyed by type name
      # @raise [ConflictError] when two serializers give one type name different values
      def lists
        @lists ||= @properties
                   .select(&:enum_type_name)
                   .reject { |property| Typelizer::OpenEnums::CLOSED_TYPE_NAMES.include?(property.enum_type_name) }
                   .group_by(&:enum_type_name)
                   .sort
                   .to_h { |name, properties| [name, values_of(name, properties)] }
      end

      # @return [Array<String>] closed list names no serializer declares any more
      def stale_closed_names
        Typelizer::OpenEnums::CLOSED_LIST_NAMES - lists.keys
      end

      # @return [Array<Hash>] every list with its values; no value outside a `closed` one is valid
      def data
        lists.map do |name, values|
          {
            name: name,
            constant: name.underscore.pluralize.upcase,
            closed: Typelizer::OpenEnums.closed?(name),
            description: Typelizer::OpenEnums.description(name),
            values: values
          }.compact
        end
      end

      # @param root [Pathname] the monorepo root
      # @return [void]
      # @raise [ConflictError] when `CLOSED_LIST_NAMES` names a list no serializer declares
      def write!(root)
        raise ConflictError, "No serializer names #{stale_closed_names.join(', ')}; remove it from CLOSED_LIST_NAMES." if stale_closed_names.any?

        super
      end

      private

      def values_of(name, properties)
        variants = properties.map { |property| property.enum.map(&:to_s) }.uniq
        return variants.first if variants.one?

        raise ConflictError, "#{name} is declared with different values: " \
                             "#{variants.map { |values| values.join(', ') }.join(' / ')}. " \
                             'Give every serializer the same list, or give the lists different names.'
      end
    end
  end
end
