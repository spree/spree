module Spree
  class CustomFieldDefinition
    # A line item definition as one product type lists it: the definition,
    # required when the type's row or the definition's own rule says so.
    #
    # A wrapper rather than a flag on the record, because one preloaded
    # definition is shared by every type that lists it, each with its own
    # `required`.
    class ForProductType < SimpleDelegator
      # @param definition [Spree::CustomFieldDefinition]
      # @param required_by_product_type [Boolean]
      def initialize(definition, required_by_product_type:)
        super(definition)
        @required_by_product_type = required_by_product_type
      end

      # @return [Spree::CustomFieldDefinition]
      def definition
        __getobj__
      end

      # @return [Boolean]
      def required?
        @required_by_product_type == true || definition.required?
      end
    end
  end
end
