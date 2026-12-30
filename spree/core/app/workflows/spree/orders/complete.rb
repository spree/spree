module Spree
  module Orders
    # The order-side completion workflow — the ONE home for everything that
    # happens when an order becomes placed. Serves both entry points:
    # checkout ({Spree::Carts::Complete} delegates its FINALIZE phase here
    # with payments already captured) and admin/B2B draft completion (which
    # may still need to process payments). Idempotent: an already-placed
    # order halts successfully, so interrupted completions replay safely.
    class Complete < Spree::Workflow
      hooks :validate

      # Set only when the order divided between sellers.
      attr_reader :order_group

      # @param order [Spree::Order]
      # @param payment_pending [Boolean] when true the order places without
      #   processing payments (B2B / invoice-later). With no payment rows the
      #   status rollup yields payment_status: 'none' — whether an unpaid
      #   placed order deserves a distinct value is the wholesale-deposit
      #   rollup work's call (docs/plans/6.0-b2b-wholesale-shipping.md phase 7)
      # @param notify_customer [Boolean, nil] admin drafts pass false to
      #   complete silently; nil (checkout) leaves customer notification on
      # @param validated [Boolean] the caller already ran its own veto, so the
      #   validate hook is skipped: checkout's finalize, whose
      #   carts.complete.validate ran before the payment was taken, and the
      #   orders a seller division places beside the one it came from
      # @return [Spree::ServiceModule::Result] value is the order, or the
      #   Spree::OrderGroup when it divided between sellers
      def perform(order:, payment_pending: false, notify_customer: nil, validated: false)
        super

        order.notify_customer = notify_customer unless notify_customer.nil?

        # Replaying finishes what an interrupted division started — a sibling
        # left in draft is an order nobody will ever ship — and answers with
        # what the first run produced, rather than reporting one seller's order
        # where it first reported the whole purchase.
        if order.completed?
          @order_group = order.order_group
          step :complete_sibling_orders
          halt!(order_group || order)
        end

        step :ensure_not_canceled

        # The promotion lock comes before the order's first read in the
        # transaction: under MySQL's repeatable read, that read fixes what the
        # limit recheck sees, so it must come after a completion that held the
        # lock first has committed.
        placed_here = Spree::Order.transaction do
          step :lock_limited_promotions unless validated

          order.with_lock do
            # A completion running alongside this one placed it while this one
            # waited for the lock. Placed, not merely in that status: it may
            # have been canceled since.
            next false if order.reload.completed?

            step :ensure_promotions_within_limits unless validated
            step :validate_order unless validated
            step :process_payments unless payment_pending || !order.payment_required?
            step :split_by_seller
            step :finalize_fulfillments
            step :freeze_returnable
            step :place_order
            step :freeze_tax_exemptions
            step :use_coupon_codes
            step :redeem_gift_card
            step :fulfill_auto_fulfillments
            step :ensure_digital_links
            true
          end
        end

        # The run that placed it announces it and finishes what follows; this
        # one answers as a replay would, so nothing after placement happens
        # twice.
        halt!(order.order_group || order) unless placed_here

        step :ensure_placed_status
        step :release_stock_reservations
        step :cancel_unused_payment_sessions
        step :update_statuses
        step :publish_order_placed
        step :complete_sibling_orders
        external_step :file_sale

        success(order_group || order)
      end

      private

      def ensure_not_canceled
        failure(order, 'Order is canceled') if order.canceled?
      end

      def lock_limited_promotions
        @locked_promotion_ids = Spree::Promotion.lock_redemptions_for(order)
      end

      # A staff draft carries the discounts it was given when it was edited.
      # Another order may have redeemed the last use of a limited promotion
      # since, so the promotion rows are locked, which queues drafts and
      # checkouts completed at once, and the limits are counted again.
      # Checkout counted them under its own lock before taking payment. A
      # limited promotion added to the order after the promotion lock was
      # taken was neither locked nor counted, so the completion stops rather
      # than lock it out of order.
      def ensure_promotions_within_limits
        held = Spree::Promotion.redemption_limited.where(id: order.discounts.promotion.select(:promotion_id)).to_a
        unlocked = held.reject { |promotion| @locked_promotion_ids.include?(promotion.id) }
        return failure(order, I18n.t('spree.promotions_changed_during_completion')) if unlocked.any?

        exhausted = held.select { |promotion| promotion.redemption_limit_reached?(order) }
        return if exhausted.empty?

        failure(order, I18n.t('spree.promotion_redemption_limit_reached', names: exhausted.map(&:name).to_sentence))
      end

      # The extension veto, under the order's row lock: a handler sees the
      # order as it is placed, and anything else that takes the lock to change
      # it waits for the outcome. Rejecting rolls the lock back before any
      # payment is processed.
      def validate_order
        ensure_line_items_present
        ensure_ship_address_present
        ensure_ships_inside_market
        ensure_available_in_market
        run_hooks :validate
      end

      # Checkout refuses an empty cart through its requirements; a staff draft
      # reaches here without them, and would place a 0.00 order and send the
      # customer a confirmation for it.
      def ensure_line_items_present
        return if order.line_items.exists?

        failure(order, I18n.t('spree.order_line_items_required'))
      end

      # Checkout refuses a cart without one through the same rule; a staff
      # draft reaches here without it, and would place a parcel nobody can
      # send. Digital and pickup orders need none.
      def ensure_ship_address_present
        return if order.ship_address.present? || !order.shipping_address_required?

        failure(order, I18n.t('spree.checkout_requirements.ship_address_required'))
      end

      # A cart refuses such an address when it is written. A staff draft takes
      # any address, and shipped outside its market it would deliver a product
      # to a country that market's exclusions never looked at.
      def ensure_ships_inside_market
        return if order.market_serves_address?(order.ship_address)

        failure(order, order.ship_address_outside_market_message)
      end

      # Checkout's requirements already refused these; a staff draft reaches
      # here without them, and an exclusion binds staff too
      # (docs/plans/6.1-product-market-availability.md).
      def ensure_available_in_market
        return if order.market.nil?

        excluded = order.line_items.includes(variant: { product: :market_availability_entries }).find do |line_item|
          product = line_item.variant&.product
          product && !product.available_in_market?(order.market)
        end
        return unless excluded

        failure(order, I18n.t('spree.cart_line_item.not_available_in_market', li_name: excluded.name, market: order.market.name))
      end

      def process_payments
        refuse_uncovered_order
        order.process_payments! unless payment_covered?

        failure(order, order.errors.full_messages.to_sentence) if order.errors.any?
        failure(order, I18n.t('spree.payment_processing_failed')) unless payment_covered?
      end

      # Files the sale under whoever made it, dividing the order into one per
      # seller when it holds several sellers' goods.
      #
      # Here because this is the one home both entry points share. Commission
      # is charged from the line item's seller while the ledger credits the
      # order's, so an order that skipped this — as one raised from the admin
      # used to — is charged for and credited to nobody.
      #
      # Runs after payment so the money is settled once against the whole
      # basket, and before placement so each seller's order is placed in its
      # own right.
      def split_by_seller
        # A sibling arrives already divided.
        return if order.order_group_id.present?

        partitions = Spree::Carts::PartitionBySeller.call(purchase: order).value
        return if partitions.empty?
        return stamp_seller(partitions.first.seller_id) if partitions.one?

        # The cart travels with it: the group becomes what that cart completed
        # into, and the row carrying its id is the replay anchor.
        result = Spree::Carts::SplitBySeller.call(order: order, partitions: partitions, cart: order.cart)
        failure(order, result.error) if result.failure?

        # The division adopts this very order as the group's first child and
        # reloads it, so it stays the row this workflow locked and the object
        # carrying the caller's notify_customer, which a freshly loaded one
        # would not.
        @order_group = result.value
        # No child order is the purchase, this one included, so the customer is
        # confirmed from the group instead and every child places silently.
        @notify_customer_of_purchase = order.notify_customer
        order.notify_customer = false
        step :allocate_payment_splits
      end

      # Nothing to divide, but the sale still belongs to whoever made it: an
      # order entirely from one seller is that seller's, and the column is what
      # their own order list reads.
      def stamp_seller(seller_id)
        return if order.seller_id == seller_id

        order.update_columns(seller_id: seller_id, updated_at: Time.current)
      end

      def allocate_payment_splits
        result = Spree::OrderGroups::AllocatePayments.call(group: order_group)
        failure(order, result.error) if result.failure?
      end

      # Typed adjustment rows are frozen once completed — the totals
      # recalculation only re-sums them, never regenerates (see
      # Spree::Carts::RecalculateTotals) — so no per-row locking is needed.
      #
      # Placement promises stock rather than moving it: an `allocated`
      # movement per fulfillment raises the level's allocated count and leaves
      # the shelf alone until the parcel actually leaves. Draft orders enter
      # here directly, which is why the write lives in this workflow.
      def finalize_fulfillments
        order.fulfillments.each do |fulfillment|
          fulfillment.finalize!
          allocate_fulfillment_stock(fulfillment)
        end
      end

      def allocate_fulfillment_stock(fulfillment)
        items = fulfillment.manifest.select { |item| item.variant.track_inventory? && item.quantity.positive? }
        return if items.empty?

        stock_location = fulfillment.stock_location
        # Lowest id first, as StockLocation#stock_level reads.
        # The movement asks each level whether its variant tracks inventory,
        # which reads the variant and its product, so both load with the levels.
        stock_levels = stock_location.stock_levels.where(variant_id: items.map { |item| item.variant.id }).
                       includes(variant: :product).order(:id).
                       group_by(&:variant_id).transform_values(&:first)

        items.each do |item|
          stock_location.allocate(item.variant, item.quantity, fulfillment, stock_level: stock_levels[item.variant.id])
        end
      end

      # The terms a customer buys under are fixed when the order is placed. A
      # draft's lines follow the catalogue only when they are saved, so a line
      # untouched since the product turned final sale is caught up here.
      def freeze_returnable
        order.line_items.includes(variant: :product).each do |line_item|
          returnable = line_item.variant.present? ? line_item.variant.returnable? : line_item.returnable
          line_item.update_column(:returnable, returnable) if line_item.returnable != returnable
        end
      end

      def place_order
        order.update!(status: 'placed', completed_at: Time.current)
      end

      # Pins what the sale was priced with, as `Carts::Complete` does for a cart.
      # A draft is its own source, so nothing needs translating — and it is the
      # path company certificates take, which left it resolving live at credit.
      def freeze_tax_exemptions
        order.update_column(:applied_tax_exemptions, order.usable_exemptions.map(&:to_snapshot))
      end

      def use_coupon_codes
        Spree::CouponCodes::CouponCodesHandler.new(order: order).use_all_codes
      end

      # A refused redemption does not fail the order: the card was already
      # drawn down when it was applied, and the customer's order is placed.
      # It is reported rather than swallowed, because a card that cannot be
      # marked spent is a discrepancy someone has to look at.
      def redeem_gift_card
        return if order.gift_card.nil?

        result = Spree.gift_card_redeem_workflow.call(gift_card: order.gift_card)
        return if result.success?

        Rails.error.report(
          Spree::Core::GatewayError.new("Gift card #{order.gift_card.id} could not be redeemed: #{result.error}"),
          handled: true,
          context: { order_id: order.id, gift_card_id: order.gift_card.id },
          source: 'spree.core'
        )
      end

      # Providers that opt into auto_fulfill? (digital delivery today) get
      # forced to ready and fulfilled through the machine so all hooks
      # (links, events, webhooks) run.
      def fulfill_auto_fulfillments
        @auto_fulfilled_line_item_ids = []

        order.fulfillments.reload.each do |fulfillment|
          next unless fulfillment.provider.auto_fulfill?
          next if fulfillment.fulfilled? || fulfillment.canceled?

          # Digital goods go out the moment the order is placed; the payment
          # gate does not apply, hence force.
          Spree.fulfillment_fulfill_workflow.call(fulfillment: fulfillment, force: true)
          @auto_fulfilled_line_item_ids.concat(fulfillment.line_items.map(&:id))
        end
      end

      # Digital links for items delivered by non-digital providers (physical
      # + download combos) — links are a digital-domain concern regardless of
      # the carrier; idempotent per quantity. Runs before the confirmation
      # email subscriber reads the links.
      def ensure_digital_links
        return unless order.with_digital_assets?

        provider = Spree::FulfillmentProvider::Digital.new
        order.digital_line_items.where.not(id: @auto_fulfilled_line_item_ids).includes(variant: :digital_assets).each do |line_item|
          provider.ensure_links_for(line_item)
        end
      end

      # Belt-and-braces for a completion interrupted between save and commit
      # in an earlier attempt.
      def ensure_placed_status
        order.update_columns(status: 'placed') unless order.reload.placed?
      end

      def release_stock_reservations
        Spree::StockReservations::Release.call(owner: order)
      end

      # A session left behind by a switched method or a second tab could still
      # be paid, charging the buyer twice. One provider call per session, so
      # it runs in a job rather than holding up placement.
      def cancel_unused_payment_sessions
        return unless order.payment_sessions.unused.exists?

        Spree::Payments::CancelUnusedSessionsJob.perform_later(order.id)
      end

      def update_statuses
        Spree::Orders::UpdateStatuses.call(order: order)
      end

      # The customer-facing side effects (newsletter, account creation, risk)
      # live in Spree::OrderPlacedSubscriber, triggered by this event.
      # order.completed is a one-release alias for 5.x webhook consumers;
      # wildcard subscribers dedupe on the metadata marker.
      def publish_order_placed
        metadata = { notify_customer: order.notify_customer }
        # The payload renders every line and parcel, read back through a lazily
        # preloading query so each association loads once rather than per row.
        payload = Spree::Order.where(id: order.id).preload_associations_lazily.take!.event_payload
        order.publish_event('order.placed', payload, metadata)
        order.publish_event('order.completed', payload, metadata.merge(deprecated_alias_of: 'order.placed'))
      end

      # Files the sale with the tax engine once, from the run that placed it,
      # after the caller's transaction commits so its lock is not held during
      # the provider call.
      def file_sale
        ActiveRecord.after_all_transactions_commit { file_tax }
      end

      def file_tax
        order.tax_provider.commit(order)
      rescue Spree::Tax::ProviderError => e
        # Not a failure: the order is placed and paid, and an unfiled sale is a
        # reporting gap to chase rather than a reason to deny the sale.
        Rails.error.report(e, context: { order_id: order.id }, source: 'spree.checkout')
      end

      # Places the orders the division produced beside this one.
      #
      # They place without processing payments, because the money was taken
      # against the whole basket before the division and the group now holds
      # it, and silently, as every child of a division does. Only the ones
      # still in draft, so a replay finishes an interrupted division instead of
      # re-placing what already went out.
      def complete_sibling_orders
        return if order_group.nil?

        pending = order_group.orders.where.not(id: order.id).where(status: 'draft').order(:id)
        pending.each { |sibling| place_sibling(sibling) }

        # The division loaded these children before placing them, and the rows
        # just placed are not those objects — anything reading the group now
        # would see drafts that no longer exist.
        order_group.orders.reset

        return unless order_group.orders.all?(&:placed?)

        order_group.publish_event('order_group.completed', nil, notify_customer: @notify_customer_of_purchase)
      end

      def place_sibling(sibling)
        result = Spree.order_complete_workflow.call(order: sibling, payment_pending: true, notify_customer: false,
                                                    validated: true)
        failure(order, result.error) if result.failure?
      end

      def payment_covered?
        paid_amount(%w[pending processing requested completed]) >= order.amount_due_at_checkout
      end

      # Refused before any payment is processed. A payment taken for an order
      # then refused stays taken: the API commits it with the refusal, and a
      # gateway never rolls a charge back. With nothing to process, nothing
      # can be taken, and processing says no payment was found.
      def refuse_uncovered_order
        return unless order.payments.checkout.exists?

        shortfall = order.amount_due_at_checkout - paid_amount(%w[checkout pending processing requested completed])
        return unless shortfall.positive?

        failure(order, I18n.t('spree.order_payments_short', amount: Spree::Money.new(shortfall, currency: order.currency).to_s))
      end

      # Net of refunds on captured payments, as Payment#amount_owed_by_order
      # counts them: money given back is owed again, except what a return
      # refunded, since those goods came back too. A payment Spree is
      # returning covers nothing.
      def paid_amount(statuses)
        order.payments.reset
        live = order.payments.valid.where(status: statuses - ['requested']).reject(&:unapplied?)
        # A requested payment counts only through the captures it awaits, as in
        # Payment#sibling_amounts: one waiting on a void has none and pays nothing.
        awaiting = if statuses.include?('requested')
                     Spree::PaymentCaptureEvent.requested.
                       where(payment_id: order.payments.valid.where(status: 'requested').select(:id)).sum(:amount)
                   else
                     0
                   end
        captured = order.payments.where(status: 'completed').reject(&:unapplied?).map(&:id)
        refunded = Spree::Refund.where(payment_id: captured).sum(:amount) - order.returned_items_refund_total
        live.sum(BigDecimal('0'), &:amount) + awaiting - refunded
      end
    end
  end
end
