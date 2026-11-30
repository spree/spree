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
        # The line with no customer input goes first, then the variant's other
        # lines in turn: a promotion taking its gift back names only the
        # variant, and the gift can sit on more than one line.
        first = Spree.line_item_by_variant_finder.new.execute(cart: cart, variant: variant, options: options)
        lines = ([first] + cart.line_items.select { |line| line.variant_id == variant.id && line.persisted? }).compact.uniq
        raise ActiveRecord::RecordNotFound if lines.empty?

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
