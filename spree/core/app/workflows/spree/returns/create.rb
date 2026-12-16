module Spree
  module Returns
    # Opens a return request for fulfilled items on a completed order.
    #
    # The `validate` hook is the seam for return-eligibility policy —
    # 30-day windows, final-sale categories, per-customer-group rules,
    # regional consumer rights. That policy is the most-customized rule in
    # commerce and deliberately does not live in core.
    class Create < Spree::Workflow
      include Spree::Orders::RefusesImported
      include Spree::Returns::ReturnableQuantity
      include Spree::Refunds::TaxCredit

      hooks :validate, :after_create

      # The created return — hook handlers read it (nil while :validate runs).
      attr_reader :return_record

      # @param order [Spree::Order] a completed order with fulfilled items
      # @param items [Array<Hash>] `[{ fulfillment_item:, quantity: }]`
      # @param stock_location [Spree::StockLocation, nil] where the goods come
      #   back to; defaults to the location that shipped them
      # @param reason [Spree::ReturnReason, nil]
      # @param memo [String, nil] customer- or staff-supplied note
      # @param created_by [Object, nil] who is opening it (see
      #   Spree.actor_classes); nil for customer self-service
      def perform(order:, items:, stock_location: nil, reason: nil, memo: nil, created_by: nil)
        super

        step :ensure_returnable
        step :normalize_items

        # Veto point — return-window and eligibility policy. Before anything
        # is written.
        run_hooks :validate

        # The tax is worked out with the return rather than after it, so no
        # return ever offers a refund whose tax nobody calculated.
        ApplicationRecord.transaction do
          step :build_return
          step :calculate_tax
        end

        run_hooks :after_create
        return_record.publish_event('return.requested')
        success(return_record.reload)
      end

      private

      def ensure_returnable
        refuse_imported(order)
        failure(order, :order_not_completed) unless order.completed?
        failure(order, :order_canceled) if order.canceled?
        failure(order, :no_items_to_return) if items.blank?
      end

      # Quantities are validated against what is actually still returnable —
      # units already returned or exchanged must not come back twice.
      def normalize_items
        @normalized_items = items.map do |item|
          fulfillment_item = item[:fulfillment_item]
          quantity = item[:quantity].to_i

          failure(order, :invalid_quantity) unless quantity.positive?
          failure(order, :item_not_on_order) unless fulfillment_item&.order_id == order.id

          { fulfillment_item: fulfillment_item, quantity: quantity }
        end

        ensure_returnable_quantities(@normalized_items, action: 'returned')
      end

      def build_return
        # Again under the order's row lock, so two requests racing for the same
        # units cannot both pass the check above.
        Spree::Order.lock.find(order.id)
        ensure_returnable_quantities(@normalized_items, action: 'returned')

        @return_record = order.returns.new(
          store: order.store,
          stock_location: stock_location || default_stock_location,
          reason: reason,
          memo: memo,
          created_by: created_by,
          status: Spree::Return.default_status
        )

        @normalized_items.each do |item|
          fulfillment_item = item[:fulfillment_item]
          @return_record.return_line_items.build(
            fulfillment_item: fulfillment_item,
            line_item: fulfillment_item.line_item,
            variant: fulfillment_item.variant,
            quantity: item[:quantity]
          )
        end

        failure(@return_record) unless @return_record.save
      end

      def calculate_tax
        with_tax_provider(return_record) { return_record.calculate_tax! }
      end

      # Where goods come back to when nobody said. Goods return where they
      # shipped from, which is right until a merchant runs a dedicated
      # returns centre — so a location that has opted out of receiving them
      # is skipped, and the seller's or the store's returns location answers
      # instead. The store default is the last resort: somewhere has to
      # take the parcel even if every flag is off.
      def default_stock_location
        shipped_from = @normalized_items.first[:fulfillment_item].fulfillment&.stock_location

        return shipped_from if shipped_from&.returns_enabled?

        seller_returns_location ||
          store_returns_location ||
          shipped_from ||
          order.store.default_stock_location
      end

      # Read off the line item rather than the order: `Order` carries no seller
      # of its own, and after the marketplace split every line on one order
      # belongs to the same seller anyway.
      def seller_returns_location
        @normalized_items.
          lazy.
          filter_map { |item| item[:fulfillment_item].line_item&.seller }.
          first&.returns_location
      end

      # A seller's return is answered by seller_returns_location above.
      def store_returns_location
        order.store.returns_location
      end
    end
  end
end
