module Spree
  module LineItems
    class FindByVariant
      # The owner's line of +variant+ that an add or an upsert lands on. Lines
      # keep what the shopper wrote on them apart, so a line matches only when
      # its shopper-written fields equal +custom_fields+: an add with none
      # matches only a line that has none.
      #
      # @param owner [Spree::Cart, Spree::Order] the line-item owner
      # @param custom_fields [Array<Hash>, nil] the shopper's `[{ key:, value: }]`
      # @return [Spree::LineItem, nil]
      def execute(variant:, owner: nil, cart: nil, order: nil, options: {}, custom_fields: nil)
        owner ||= cart || order
        line_items = if owner.line_items.loaded?
                       owner.line_items.select { |li| li.variant_id == variant.id && !li.destroyed? }
                     else
                       owner.line_items.where(variant_id: variant.id).includes(:custom_fields).order(:id).to_a
                     end
        return if line_items.empty?

        signature = custom_fields.present? ? Spree::LineItem.storefront_custom_field_signature_for(variant.product, custom_fields) : {}
        line_item = line_items.detect { |li| li.storefront_custom_field_signature == signature }

        if line_item
          Spree.cart_compare_line_items_service.call(order: owner, line_item: line_item, options: options).value
        end

        line_item
      end
    end
  end
end
