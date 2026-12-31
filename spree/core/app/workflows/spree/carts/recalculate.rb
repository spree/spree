module Spree
  module Carts
    class Recalculate < Spree::Workflow
      hooks :set_promotion_context, :after_recalculate

      # Promotion context contributed by set_promotion_context handlers,
      # readable by later hooks.
      attr_reader :promotion_context

      # @param cart [Spree::Cart, Spree::Order] draft orders ride the same pipeline
      # @param line_item [Spree::LineItem, nil] the item whose change triggered this
      # @param options [Hash] +excluded_promotion_ids:+ lists promotions to leave out of activation,
      #   for callers that are removing a promotion's effects; +keep_delivery_selection:+ is false when the
      #   cart ships somewhere new, so the delivery chosen for the old destination is not carried over
      def perform(cart: nil, order: nil, line_item: nil, line_item_created: false, options: {})
        if order
          Spree::Deprecation.warn('Calling Spree::Carts::Recalculate with order: is deprecated and will be removed in Spree 6.3. Pass cart: instead.')
          cart ||= order
        end
        super(cart: cart, line_item: line_item, line_item_created: line_item_created, options: options)

        # A tax refusal happens after the proposals are replaced. The
        # savepoint puts the previous proposals and totals back, including
        # when a caller already has a transaction open.
        begin
          ApplicationRecord.transaction(requires_new: true) do
            step :unapply_stale_payment_sources
            # Proposals and promotions need the merchandise total first. The
            # registered totals workflow quotes tax once, after both, and a
            # replacement runs at that same step.
            step :refresh_subtotals
            step :rebuild_delivery_proposals
            step :activate_promotions
            # Typed rows (discounts + tax) are rebuilt by the full recalculation.
            step :final_recalculation, with: -> { Spree.cart_recalculate_totals_workflow }
          end
        rescue StandardError, FailureSignal
          # The savepoint put the rows back; this object still holds the rebuild.
          cart.reload
          raise
        end

        run_hooks :after_recalculate
        success(line_item)
      end

      private

      # A gift card's payment stays, since RecalculateTotals resizes it to the
      # new total; plain store credit is never resized, so it is dropped.
      def unapply_stale_payment_sources
        stale = cart.payments.store_credits.checkout
        stale = stale.where.not(source: cart.gift_card.store_credits) if cart.gift_card.present?
        stale.destroy_all
      end

      # Merchandise total and unit count, on this object. Promotions read
      # item_total, and a digital cart reads total_quantity, before the
      # totals workflow persists the money. Delivery calculators read the
      # package, not these totals.
      def refresh_subtotals
        lines = cart.line_items.reload
        cart.item_total = lines.sum(0.to_d, &:amount)
        cart.total_quantity = lines.sum(&:quantity)
      end

      def rebuild_delivery_proposals
        return cart.rebuild_fulfillments!(keep_selection: false) if options[:keep_delivery_selection] == false

        cart.ensure_updated_fulfillments
      end

      # Extensions contribute eligibility data (customer segment, campaign
      # attribution) before promotions are evaluated. Core's handler reads
      # the cart directly; the context is exposed for handlers and for a
      # promotion handler swapped in via Spree::Dependencies.
      def activate_promotions
        @promotion_context = run_hooks :set_promotion_context

        ::Spree::PromotionHandler::Cart.new(
          cart, line_item, excluded_promotion_ids: options[:excluded_promotion_ids] || []
        ).activate
      end
    end
  end
end
