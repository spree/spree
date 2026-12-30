module Spree
  module OrderChanges
    # Appends one proposed mutation to a pending change set. Nothing touches
    # the order until the set is confirmed.
    #
    # The `validate` hook is where an extension refuses an edit — a window
    # after which orders are locked, a product that may not be added after
    # placement — with `workflow.errors.add(...)` and `workflow.reject!`.
    class AddAction < Spree::Workflow
      hooks :validate

      attr_reader :action

      # @param order_change [Spree::OrderChange] must be pending
      # @param kind [String] one of Spree::OrderChangeAction::KINDS
      # @param line_item [Spree::LineItem, nil]
      # @param variant [Spree::Variant, nil]
      # @param quantity [Integer, nil]
      # @param fulfillment [Spree::Fulfillment, nil]
      # @param delivery_method [Spree::DeliveryMethod, nil]
      # @param discount [Spree::Discount, nil] the manual row to update or remove
      # @param fee [Spree::Fee, nil] the row to update or remove
      # @param fee_kind [String, nil] one of Spree::Fee::KINDS
      # @param extension_attributes [Hash] what an extension adds to the discount or fee, not kept on the action
      # @param label [String, nil] a discount's or fee's name
      # @param value [Numeric, String, nil] what a new discount takes off: money for `flat`, a rate for `percent`
      # @param value_type [String, nil] 'flat' or 'percent'
      # @param amount [Numeric, String, nil] a discount row's new amount, zero or less; a fee's, zero or more
      # @param metadata [Hash]
      def perform(order_change:, kind:, line_item: nil, variant: nil, quantity: nil, fulfillment: nil,
                  delivery_method: nil, discount: nil, label: nil, value: nil, value_type: nil, amount: nil,
                  fee: nil, fee_kind: nil, extension_attributes: {}, metadata: {})
        super

        failure(order_change, :order_change_not_pending) unless order_change.pending?
        step :build_action
        begin
          run_hooks :validate
          step :save_action
        rescue Spree::Workflow::FailureSignal
          # Off the collection, so a refused action is not saved with the set.
          order_change.actions.delete(action)
          raise
        end

        success(action)
      end

      private

      def build_action
        @action = order_change.actions.build(
          kind: kind.to_s,
          line_item: line_item,
          # A discount or fee on a line is about the line, not its product.
          variant: variant || (line_item&.variant unless money_row_kind?),
          quantity: quantity,
          fulfillment: fulfillment,
          delivery_method: delivery_method,
          discount: discount,
          fee: fee,
          extension_attributes: extension_attributes,
          # A removed row is destroyed, so the action keeps what it said. The
          # row's own values win: what the caller sent would be a false record.
          label: removed_row&.label || label,
          value: value,
          value_type: value_type || ('flat' if kind.to_s == 'add_discount'),
          amount: removed_row&.amount || amount,
          fee_kind: (removed_row.kind if removed_row.is_a?(Spree::Fee)) || fee_kind || ('surcharge' if kind.to_s == 'add_fee'),
          # Loaded once and then kept, so adding many actions counts none of them twice.
          position: order_change.actions.load.size,
          metadata: metadata.to_h
        )
      end

      def money_row_kind?
        (Spree::OrderChangeAction::DISCOUNT_KINDS + Spree::OrderChangeAction::FEE_KINDS).include?(kind.to_s)
      end

      def removed_row
        case kind.to_s
        when 'remove_discount' then discount
        when 'remove_fee' then fee
        end
      end

      def save_action
        failure(action) unless action.save
      end
    end
  end
end
