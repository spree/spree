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
      # @param recipient [Hash, nil, Symbol] for a gift card variant, who the
      #   line is for: two recipients are two lines, and nil matches only a
      #   line without one. Left at :any, recipients are not compared.
      # @return [Spree::LineItem, nil]
      def execute(variant:, owner: nil, cart: nil, order: nil, options: {}, custom_fields: nil, recipient: :any)
        owner ||= cart || order
        line_items = if owner.line_items.loaded?
                       owner.line_items.select { |li| li.variant_id == variant.id && !li.destroyed? }
                     else
                       owner.line_items.where(variant_id: variant.id).order(:id).to_a
                     end
        line_items = line_items.select { |li| same_recipient?(li, recipient) } if variant.gift_card? && recipient != :any
        return if line_items.empty?

        ActiveRecord::Associations::Preloader.new(records: line_items, associations: :custom_fields).call

        # A cart with no customer input on these lines needs no product read.
        if custom_fields.blank? && line_items.all? { |li| li.storefront_custom_field_signature.empty? }
          line_item = line_items.first
        else
          # Every value the shopper wrote counts, a field since dropped from
          # the product's type included: lines whose values differ never merge.
          signature = Spree::LineItem.storefront_custom_field_signature_for(variant.product, custom_fields)
          line_item = line_items.detect { |li| li.storefront_custom_field_signature == signature }
        end

        if line_item
          Spree.cart_compare_line_items_service.call(order: owner, line_item: line_item, options: options).value
        end

        line_item
      end

      private

      def same_recipient?(line_item, recipient)
        current = line_item.gift_card_recipient
        return recipient.blank? if current.nil?

        current.same_as?(recipient)
      end
    end
  end
end
