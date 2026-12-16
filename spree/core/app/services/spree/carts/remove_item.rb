module Spree
  module Carts
    class RemoveItem
      prepend Spree::ServiceModule::Base

      def call(cart: nil, order: nil, variant: nil, quantity: nil, options: nil)
        if order
          Spree::Deprecation.warn('Calling Spree::Carts::RemoveItem with order: is deprecated and will be removed in Spree 6.3. Pass cart: instead.')
          cart ||= order
        end
        options ||= {}
        quantity ||= 1

        ActiveRecord::Base.transaction do
          line_item = remove_from_line_item(cart: cart, variant: variant, quantity: quantity, options: options)
          Spree.cart_recalculate_workflow.call(line_item: line_item,
                                              cart: cart,
                                              options: options)
          success(line_item)
        end
      end

      private

      def remove_from_line_item(cart:, variant:, quantity:, options:)
        # Taken from the variant's lines without customer input, in turn: a
        # promotion taking its gift back names only the variant, and what a
        # shopper wrote on a line is theirs, not the gift's.
        ActiveRecord::Associations::Preloader.new(records: cart.line_items.to_a, associations: :custom_fields).call
        lines = cart.line_items.select do |line|
          line.variant_id == variant.id && line.persisted? && line.storefront_custom_field_signature.empty? &&
            Spree.cart_compare_line_items_service.new.call(order: cart, line_item: line, options: options).value
        end
        if lines.empty?
          # Only lines the shopper wrote on: nothing of the gift's to take.
          kept = cart.line_items.detect { |line| line.variant_id == variant.id && line.persisted? }
          return kept || raise(ActiveRecord::RecordNotFound)
        end

        remaining = quantity
        lines.each do |line_item|
          break unless remaining.positive?

          taken = [line_item.quantity, remaining].min
          remaining -= taken
          line_item.quantity -= taken
          line_item.quantity.zero? ? cart.line_items.destroy(line_item) : line_item.save!
        end

        lines.first
      end
    end
  end
end
