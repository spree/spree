module Spree
  module Carts
    # Completes a cart into an immutable order — a three-phase flow with
    # explicit transaction boundaries. External payment I/O never runs inside
    # a DB transaction; everything after a successful charge is small,
    # idempotent and resumable (docs/plans/6.0-cart-order-split.md).
    #
    #   PREPARE  (locked txn)      replay → TTL guard → in-lock recalculation
    #                              → drift guard → validate → draft order +
    #                              copies (unique orders.cart_id)
    #   PAYMENT  (external_step)   offline methods collapse into FINALIZE;
    #                              gateways run outside any txn — a
    #                              pre-capture failure pops the armed
    #                              on_flow_failure compensation
    #   FINALIZE (own txn)         inventory + counters + draft→placed +
    #                              cart.completed_at + UpdateStatuses;
    #                              events after commit
    class Complete < Spree::Workflow
      COMPLETING_TTL = Spree::Cart::COMPLETING_CLAIM_TTL

      hooks :validate, :before_finalize, :after_finalize

      # Hook handlers read this plus the argument readers.
      # +order_group+ is set only when the cart spanned more than one seller.
      attr_reader :order, :order_group

      # @param cart [Spree::Cart, Spree::Order] a draft order funnels into
      #   the same finalize semantics
      # @param expected_total [String, BigDecimal, nil] client-side total for
      #   the drift guard
      # @param payment_pending [Boolean] complete without processing payments
      #   (B2B / invoice-later)
      def perform(cart:, expected_total: nil, payment_pending: false)
        super
        @token_was = cart.token

        # Legacy signature bridge: completing an already-created draft order
        # (admin/B2B path) reuses the same finalize semantics.
        step :complete_draft_order if cart.is_a?(Spree::Order)

        # P1 — replay: a double-clicked Place Order must get the order back.
        step :replay_completed

        # Last chance to catch a contract price that moved while the customer
        # was in checkout. Outside the lock, since an external provider is a
        # network call and the lock is held across the whole placement.
        external_step :confirm_prices

        cart.with_lock do
          step :lock_limited_promotions
          step :guard_concurrent_completion
          step :guard_replaced_token
          step :guard_coupon_code
          step :guard_stale_delivery_rates
          step :recalculate_in_lock
          step :recheck_limited_promotions
          step :verify_expected_total
          step :validate_cart
          step :mark_completing
          step :create_draft_order, on_flow_failure: :rollback_draft_order
        end

        external_step :process_payments if order.payment_required? && !payment_covered?(order)

        run_hooks :before_finalize
        step :finalize_completion
        run_hooks :after_finalize
        # A split checkout answers with the group: it is what the customer
        # bought, and the orders inside it are how it will be fulfilled.
        success(order_group || order)
      rescue ActiveRecord::RecordNotUnique
        # Concurrent completion lost the unique orders.cart_id race —
        # re-enter: the replay step returns the winner's order (or the TTL
        # guard reports completion_in_progress).
        self.class.call(cart: cart.reload, expected_total: expected_total, payment_pending: payment_pending)
      end

      private

      # Admin/B2B draft orders bypass the cart — the order-side completion
      # workflow (Spree::Orders::Complete) owns that path end to end.
      def complete_draft_order
        result = Spree.order_complete_workflow.call(order: cart, payment_pending: payment_pending)
        failure(result.value, result.error) if result.failure?

        halt!(result.value)
      end

      # An existing order here means a previous attempt died mid-pipeline —
      # re-verify payment coverage on drafts, then re-run FINALIZE
      # (idempotent, and the only healer for the crash window between the
      # order commit and the cart stamp).
      def replay_completed
        result = completion_result(cart)
        return if result.nil?
        # Read from the row: the cart in hand is the one the caller was
        # authorized with, before a buyer may have taken it over.
        return token_replaced! if cart.class.unscoped.where(id: cart.id).pick(:token) != @token_was

        return replay_group(result) if result.is_a?(Spree::OrderGroup)

        halt!(result) if result.canceled?

        if !result.placed? && result.payment_required? && !payment_covered?(result)
          failure(cart, code: 'payment_failed', message: I18n.t('spree.payment_processing_failed'))
        end

        finalize!(cart, result)
        halt!(order_group || result)
      end

      # The split already ran, so the money and the division are settled — what
      # may not have finished is placing the children. Re-running finalize
      # against the group picks up wherever it stopped.
      def replay_group(group)
        @order_group = group
        @order = group.orders.first
        finalize!(cart, order)
        halt!(group)
      end

      def guard_concurrent_completion
        # Not completion_claimed?: that also holds a cart whose payment session
        # settled, and completing such a cart is exactly what has to happen.
        failure(cart, code: 'completion_in_progress') if cart.completion_attempt_claimed?
      end

      # The cart's token was replaced, handing it to another buyer, after
      # this request was authorized with the old one.
      def guard_replaced_token
        token_replaced! if cart.token != @token_was
      end

      def token_replaced!
        failure(cart, code: 'cart_token_replaced', message: I18n.t('spree.cart_token_replaced'))
      end

      # A batch code this cart no longer holds no longer discounts it, so the
      # shopper would be charged more than the total they last saw, and the
      # order would name a code it never used.
      def guard_coupon_code
        return unless cart.coupon_code_unavailable?

        failure(cart, code: 'coupon_code_unavailable', message: I18n.t('spree.coupon_code_unavailable'))
      end

      # A delivery method changed since the delivery options were quoted, so
      # they are quoted again. When that changes the chosen delivery or its
      # price — the method was hidden, deleted or repriced — the shopper has
      # not seen what they would be charged, so completion is refused and the
      # quote rolls back with it; the next read of the cart quotes again.
      #
      # A cart a gateway already took money for keeps the quote it was paid
      # at: nothing re-quotes it while the payment session holds it, so a
      # refusal here would leave the buyer charged without an order.
      def guard_stale_delivery_rates
        return if cart.payment_session_settled?

        chosen_before = chosen_deliveries
        return unless cart.refresh_stale_delivery_rates!
        return if chosen_deliveries == chosen_before

        failure(cart, code: 'cart_changed', current_total: cart.total)
      rescue Spree::Tax::ProviderError => e
        tax_failure(e)
      end

      # Per origin, since each ships its own parcel; and with the service,
      # since a carrier method quotes one rate per service.
      #
      # @return [Array<Array>] the origin, delivery method, carrier, service and cost of each selected rate
      def chosen_deliveries
        Spree::DeliveryRate.joins(:fulfillment).
          where(Spree::Fulfillment.table_name => { cart_id: cart.id }, selected: true).
          pluck(Spree::Fulfillment.arel_table[:stock_location_id], :delivery_method_id, :carrier, :service_level, :cost).
          sort_by { |row| row.map(&:to_s) }
      end

      # Line prices are asked again before the in-lock recalculation computes
      # the totals about to be charged, rather than trusted from earlier
      # requests; {#lines_to_confirm} says which lines.
      #
      # A cart a gateway already took money for keeps the prices it was paid
      # at, for the reason the delivery quote does. One naming a company its
      # buyer has left is refused by validation, which says why.
      def confirm_prices
        return if cart.store.nil?
        return if cart.is_a?(Spree::Order) && cart.completed?
        return if cart.payment_session_settled? || cart.company_standing_lost?

        lines = cart.line_items.to_a
        line_items = lines_to_confirm(lines)
        return if line_items.empty?

        @confirmed_company_id = cart.resolved_company&.id
        # Taken from the lines the quote reads, so a change made after they
        # were loaded shows as a difference inside the lock.
        @confirmed_lines = lines.map { |line_item| [line_item.id, line_item.variant_id, line_item.quantity] }.sort
        result = Spree::Carts::PriceItems.new.call(cart: cart, line_items: line_items)
        failure(cart, code: 'provider_unavailable', message: result.error.to_s) if result.failure?

        @confirmed_prices = result.value
      end

      # An external engine is asked about every line. The store's own catalog
      # is asked about the lines a price list priced: a list applies only
      # while the buyer qualifies for it, and a line keeps the figure it was
      # added at — so a buyer removed from a company would otherwise check out
      # at the company's catalog prices.
      def lines_to_confirm(line_items)
        return line_items unless cart.store.internal_pricing?

        line_items.select { |line_item| line_item.price_list_id.present? }
      end

      # A promotion with a usage limit, or one redemption per customer, is
      # counted from the discounts of orders other checkouts committed. Two
      # carts completed at once would each count before the other committed
      # and both qualify, so the promotion rows are locked first, before
      # anything is read, and the in-lock recalculation counts against what
      # the checkout before this one redeemed.
      #
      # @return [Array<Integer>] the promotions this call newly locked
      def lock_limited_promotions
        @locked_promotion_ids ||= []
        newly_locked = Spree::Promotion.lock_redemptions_for(cart) - @locked_promotion_ids
        @locked_promotion_ids.concat(newly_locked)
        newly_locked
      end

      # The in-lock recalculation can bring in a limited coupon promotion the
      # cart held a code for but did not qualify for before. Automatic ones were
      # locked up front. It is locked now and the cart recalculated once more.
      def recheck_limited_promotions
        recalculate_in_lock if lock_limited_promotions.any?
      end

      def recalculate_in_lock
        # Read once under the lock and stamped on the draft order, so a role
        # change landing between this check and the stamp cannot move the
        # sale to another company, or to none, after it was priced.
        @sale_company = cart.resolved_company
        # Settled since the prices were confirmed, by a webhook say: it keeps the prices it was paid at.
        return recalculate_paid_cart if cart.payment_session_settled?

        if @confirmed_prices.present?
          # The prices were confirmed outside the lock. If the buyer's company
          # or the lines changed since, they answer for a sale this no longer is.
          if @sale_company&.id != @confirmed_company_id || line_inputs != @confirmed_lines
            return failure(cart, code: 'cart_changed', current_total: cart.total)
          end

          Spree::Carts::PriceItems.apply(@confirmed_prices)
        end
        cart.recalculate_totals!
      rescue Spree::Tax::ProviderError => error
        tax_failure(error)
      end

      # The cart keeps the tax it was paid at when the engine refuses (a
      # wallet's billing address arrives with the payment) or cannot be
      # reached, rather than leave the buyer charged without an order.
      def recalculate_paid_cart
        # A savepoint, so what the recalculation wrote before the error rolls back.
        cart.class.transaction(requires_new: true) { cart.recalculate_totals! }
      rescue Spree::Tax::ProviderError => e
        Rails.error.report(e, context: { order_id: cart.id }, source: 'spree.checkout')
        cart.reload
      end

      # Read from the table, not the cart's loaded lines, so a change another
      # request made shows.
      def line_inputs
        Spree::LineItem.where(cart_id: cart.id).order(:id).pluck(:id, :variant_id, :quantity)
      end

      def tax_failure(error)
        # The engine that decides this sale's tax did not produce any.
        # Completing anyway would place an order whose tax nobody computed, so
        # the sale is refused — as a failure the caller can render, not as an
        # exception that reads like a broken checkout.
        Rails.error.report(error, context: { order_id: cart.id }, source: 'spree.checkout')

        if error.is_a?(Spree::Tax::CalculationRefused)
          # The engine said no to this request. Its message names the problem —
          # the postcode, the missing company code — and asking the customer to
          # retry would be asking them to repeat something that cannot work.
          failure(cart, code: 'tax_calculation_refused', message: error.message.to_s)
        else
          # It could not be asked. Retrying may work, and the reason belongs in
          # the error tracker rather than the response: the raw message names
          # the endpoint and the transport, which tells a shopper nothing and
          # tells everyone else too much.
          failure(cart, code: 'tax_provider_unavailable',
                        message: I18n.t('spree.cart_line_item.tax_unavailable'))
        end
      end

      def verify_expected_total
        if expected_total.present? && BigDecimal(expected_total.to_s) != cart.total
          failure(cart, code: 'cart_changed', current_total: cart.total)
        end
      end

      # Core's own checkout requirements first, then the extension veto —
      # a handler that rejects here does so before any money moves and
      # before the draft order exists, so the lock's rollback is the undo.
      def validate_cart
        validation = Spree::Checkout::Requirements.new(cart).call(completion: true)
        failure(cart, code: 'validation_failed', errors: validation) if validation.any?

        run_hooks :validate
      end

      def mark_completing
        cart.update_columns(completing_at: Time.current)
      end

      def create_draft_order
        # Reloaded because the copier writes the totals with update_columns,
        # which leaves this instance holding the zeros it was built with —
        # and the payment decision immediately below is made against them.
        @order = create_draft_order!(cart).reload
      end

      def process_payments
        order.process_payments!
        return if payment_covered?(order)

        failure(cart, code: 'payment_failed',
                      message: order.errors.full_messages.to_sentence.presence || I18n.t('spree.payment_processing_failed'))
      rescue Spree::Core::GatewayError => e
        failure(cart, code: 'payment_failed', message: e.message)
      end

      def finalize_completion
        finalize!(cart, order)
      end

      # Y3 — armed when PREPARE commits; a pre-capture payment failure pops
      # it. Post-capture (or covered net-terms) failures must resume through
      # the sweeper instead — the draft is never destroyed once money moved
      # or completion could still finalize.
      def rollback_draft_order
        return if order.nil?
        # Once the checkout has divided, this is no longer a lone draft that can
        # be thrown away: its money sits on the group and its siblings hold the
        # rest of the basket. A failure after that point resumes through the
        # sweeper like any other finalize failure.
        return if order_group.present?
        return if order.payments.valid.completed.reject(&:unapplied?).any? || payment_covered?(order)

        ApplicationRecord.transaction do
          order.payments.update_all(order_id: nil, cart_id: cart.id)
          order.payment_sessions.update_all(order_id: nil, cart_id: cart.id)
          repoint_reservation_lines!(order, @copied_line_items.invert)
          order.stock_reservations.update_all(order_id: nil, cart_id: cart.id)
          Spree::CouponCode.where(order_id: order.id).update_all(order_id: nil, cart_id: cart.id)
          order.reload.destroy!
          cart.update_columns(completing_at: nil)
        end
      end

      # Exactly one of these is ever set: the bare order a single-partition
      # cart completed into, or the group a multi-seller one did.
      def completion_result(cart)
        cart.order_group || cart.order
      end

      # P7 — the copy contract: the order receives copies (line items with
      # typed money lines re-pointed, fulfillments + selected rates, address
      # copies); money records (payments, sessions, reservations, coupon
      # codes) re-point — external transaction references must never fork.
      #
      # The cart's metadata is copied whole: storefronts and checkout
      # requirements keep what they collected about the purchase there, and it
      # has to outlive the cart. The order is new at this point, so there is
      # nothing on it to merge with — the cart's hash simply becomes the
      # order's. A deep copy, so a later edit to either record can never reach
      # the other through a shared nested hash.
      def create_draft_order!(cart)
        order = nil
        ApplicationRecord.transaction do
          order = cart.store.orders.new(
            cart: cart,
            status: 'draft',
            email: cart.email,
            currency: cart.currency,
            locale: cart.locale,
            market: cart.market,
            channel: cart.channel,
            company: defined?(@sale_company) ? @sale_company : cart.resolved_company,
            customer: cart.customer,
            token: cart.token,
            accept_marketing: cart.accept_marketing,
            coupon_code: cart.read_attribute(:coupon_code),
            preferred_stock_location_id: cart.preferred_stock_location_id,
            customer_note: cart.customer_note,
            po_number: cart.po_number,
            gift_card: cart.gift_card,
            last_ip_address: cart.last_ip_address,
            **cart.slice(*Spree::Purchase::Agent::COLUMNS),
            metadata: cart.metadata.to_h.deep_dup,
            ship_address: cart.ship_address&.snapshot,
            bill_address: cart.bill_address&.snapshot
          )
          order.save!

          # Copied lines validate against the new order, so its own holds must already belong to it.
          cart.stock_reservations.update_all(order_id: order.id, cart_id: nil)
          line_item_map = copy_line_items!(cart, order)
          Spree::LineItem.copy_custom_fields_onto_copies!(line_item_map)
          @copied_line_items = line_item_map
          repoint_reservation_lines!(order, line_item_map)
          fulfillment_map = copy_fulfillments!(cart, order, line_item_map)
          fee_map = copy_typed_lines!(cart, order, line_item_map, fulfillment_map)
          copy_promotions!(cart, order)
          copy_tax_identifier!(cart, order)
          copy_tax_exemptions!(cart, order, line_item_map, fulfillment_map, fee_map)
          order.copy_po_document_from!(cart)
          order.copy_custom_fields_from!(cart)
          repoint_money_records!(cart, order)
          Spree.cart_copiers.each { |copier| copier.call(cart: cart, order: order, line_item_map: line_item_map) }

          order.update_columns(
            item_total: cart.item_total,
            total_quantity: cart.total_quantity,
            adjustment_total: cart.adjustment_total,
            included_tax_total: cart.included_tax_total,
            additional_tax_total: cart.additional_tax_total,
            taxable_adjustment_total: cart.taxable_adjustment_total,
            non_taxable_adjustment_total: cart.non_taxable_adjustment_total,
            discount_total: cart.discount_total,
            fee_total: cart.fee_total,
            delivery_total: cart.delivery_total,
            total: cart.total,
            payment_total: cart.payment_total
          )
        end
        order
      end

      # Seller splitting follows the copied line ids. Compensation applies the
      # inverse map before deleting those copies, keeping the cart's holds alive.
      def repoint_reservation_lines!(order, line_item_map)
        line_item_map.each do |source, target|
          order.stock_reservations.where(line_item_id: source.id).update_all(line_item_id: target.id)
        end
      end

      # Freezes the buyer's tax registration onto the order, stamped with which
      # link of the chain won. A copy rather than a reference: the customer can
      # change or withdraw the number later, and the placed order's tax still
      # has to be explainable. Consumer sales copy nothing.
      def copy_tax_identifier!(cart, order)
        resolved = cart.resolved_tax_identifier
        return if resolved.nil?

        attributes = resolved.attributes.except('id', 'owner_type', 'owner_id',
                                                'created_at', 'updated_at')
        order.create_tax_identifier!(attributes.merge('source' => source_of(resolved)))
      end

      # Freezes the exemption evidence the sale was priced with, beside the
      # registration and for the same reason. A certificate lapses on its own
      # date with nothing written to it, can be revoked, and is destroyed with
      # its company — so a provider re-resolving at commit or refund time would
      # file a credit for an exempt sale as a consumer refund and declare tax
      # that was never collected. Read from the cart, which is what was priced.
      #
      # An empty list is still written: "found no claim" and "placed before this
      # existed" are different facts, and the reader tells them apart.
      def copy_tax_exemptions!(cart, order, line_item_map, fulfillment_map, fee_map)
        translation = exemption_item_ids(line_item_map, fulfillment_map, fee_map)
        claims = cart.usable_exemptions.map { |claim| reown_claim(claim, translation) }

        order.update_column(:applied_tax_exemptions, claims)
      end

      # An override names its line by prefixed id, and completion mints new ones.
      # Left as the cart's it matches nothing — which widens the claim rather
      # than narrowing it, exempting every line instead of carving one out.
      def reown_claim(claim, translation)
        snapshot = claim.to_snapshot
        overrides = Array(snapshot['item_overrides'])
        return snapshot if overrides.empty?

        snapshot.merge(
          'item_overrides' => overrides.map do |override|
            reowned = translation[override['item_id'].to_s]
            next override.merge('item_id' => reowned) if reowned

            # It narrowed nothing while the cart was priced either, so it is
            # left alone and reported rather than dropped.
            report_unmatched_override(override)
            override
          end
        )
      end

      # Cart prefixed id → order prefixed id, encoded from the ids the copy maps
      # already carry rather than by reloading the records.
      def exemption_item_ids(line_item_map, fulfillment_map, fee_map)
        translation = {}

        line_item_map.each do |cart_line_item, order_line_item|
          translation[cart_line_item.prefixed_id] = order_line_item.prefixed_id
        end
        { Spree::Fulfillment => fulfillment_map, Spree::Fee => fee_map }.each do |klass, ids|
          ids.each do |cart_id, order_id|
            translation[klass.prefixed_id_for(cart_id)] = klass.prefixed_id_for(order_id)
          end
        end

        translation
      end

      def report_unmatched_override(override)
        Rails.error.report(
          Spree::Tax::UnusableExemptionError.new(
            "A tax exemption override named #{override['item_id'].inspect}, which is not part of this sale"
          ),
          handled: true,
          context: { item_id: override['item_id'] },
          source: 'spree.core'
        )
      end

      # Which link of the chain produced the snapshot, so a placed order's tax
      # treatment names its own reason.
      def source_of(resolved)
        case resolved.owner
        when Spree::Cart then 'override'
        when Spree::Company then 'company'
        else 'customer'
        end
      end

      # Copies carry skip_tax_estimation: the cart's tax rows are copied onto the
      # order a few lines below, so estimating per copied item would ask the
      # provider a question whose answer is discarded — and for an external
      # engine that is a billable remote call per line item, inside the
      # completion lock.
      #
      # Each copy is handed the cart line's variant, loaded once for every
      # line, so validating the copies reads its product, stock and tax
      # category for all of them at once rather than per line.
      def copy_line_items!(cart, order)
        cart_line_items = cart.line_items.reload.to_a
        ActiveRecord::Associations::Preloader.new(
          records: cart_line_items,
          associations: { variant: [{ product: %i[store product_publications tax_category] }, { stock_levels: %i[stock_location active_stock_reservations] }] }
        ).call

        cart_line_items.index_with do |cart_line_item|
          attributes = cart_line_item.attributes.except('id', 'cart_id', 'created_at', 'updated_at')
          line_item = order.line_items.new(attributes.merge('order_id' => order.id))
          line_item.variant = cart_line_item.variant if cart_line_item.variant
          line_item.skip_tax_estimation = true
          line_item.save!
          line_item
        end
      end

      # @return [Hash{Integer => Integer}] cart fulfillment id → order fulfillment id
      def copy_fulfillments!(cart, order, line_item_map)
        line_items_by_cart_line_item_id = line_item_map.transform_keys(&:id)

        cart_fulfillments = cart.fulfillments.reload.to_a
        ActiveRecord::Associations::Preloader.new(records: cart_fulfillments, associations: %i[selected_delivery_rate fulfillment_items]).call

        cart_fulfillments.each_with_object({}) do |cart_fulfillment, map|
          attributes = cart_fulfillment.attributes.except('id', 'cart_id', 'number', 'tracking', 'created_at', 'updated_at')
          fulfillment = order.fulfillments.create!(attributes.merge('order_id' => order.id, 'address_id' => order.ship_address_id))

          if (selected = cart_fulfillment.selected_delivery_rate)
            rate_attributes = selected.attributes.except('id', 'created_at', 'updated_at')
            fulfillment.delivery_rates.create!(rate_attributes.merge('fulfillment_id' => fulfillment.id))
          end

          cart_fulfillment.fulfillment_items.each do |item|
            item_attributes = item.attributes.except('id', 'created_at', 'updated_at')
            line_item = line_items_by_cart_line_item_id.fetch(item.line_item_id)
            fulfillment_item = fulfillment.fulfillment_items.new(
              item_attributes.merge('fulfillment_id' => fulfillment.id, 'order_id' => order.id)
            )
            # Objects rather than ids, so validating the copy does not look
            # each of them up again.
            fulfillment_item.line_item = line_item
            fulfillment_item.variant = line_item.variant if line_item.variant_id == item.variant_id
            fulfillment_item.save!
          end

          map[cart_fulfillment.id] = fulfillment.id
        end
      end

      # The cart's rows are the record of what the sale was costed at, so the
      # order receives them verbatim rather than being re-estimated.
      # Fees before tax lines, because a fee is something tax is charged on: a
      # tax line copied first would reach the order still naming the cart's
      # fee, and that row is then destroyed with it.
      #
      # @return [Hash{Integer => Integer}] cart fee id → order fee id, which an
      #   exemption override may name
      def copy_typed_lines!(cart, order, line_item_map, fulfillment_map)
        line_item_id_map = line_item_map.transform_keys(&:id).transform_values(&:id)
        fee_map = {}

        [Spree::Fee, Spree::Discount, Spree::TaxLine].each do |klass|
          klass.where(cart_id: cart.id).find_each do |row|
            attributes = row.attributes.except('id', 'cart_id', 'created_at', 'updated_at')
            attributes['order_id'] = order.id

            if row.respond_to?(:line_item_id) && row.line_item_id
              attributes['line_item_id'] = line_item_id_map[row.line_item_id]
              next if attributes['line_item_id'].nil?
            end
            if row.respond_to?(:fulfillment_id) && row.fulfillment_id
              attributes['fulfillment_id'] = fulfillment_map[row.fulfillment_id]
              next if attributes['fulfillment_id'].nil?
            end
            if row.respond_to?(:fee_id) && row.fee_id
              attributes['fee_id'] = fee_map[row.fee_id]
              next if attributes['fee_id'].nil?
            end

            copy = klass.create!(attributes)
            fee_map[row.id] = copy.id if klass == Spree::Fee
          end
        end

        fee_map
      end

      def copy_promotions!(cart, order)
        cart.order_promotions.find_each do |cart_promotion|
          order.order_promotions.find_or_create_by!(promotion_id: cart_promotion.promotion_id)
        end
      end

      def repoint_money_records!(cart, order)
        cart.payments.update_all(order_id: order.id, cart_id: nil)
        cart.payment_sessions.update_all(order_id: order.id, cart_id: nil)
        Spree::CouponCode.where(cart_id: cart.id).update_all(order_id: order.id, cart_id: nil)
        order.payments.reset
      end

      # Completion gates on "a valid payment exists covering what is owed at
      # checkout", never on paid? — a net-terms order completes with a
      # pending payment. A payment Spree is returning covers nothing.
      def payment_covered?(order)
        order.payments.reset
        live = order.payments.valid.where(status: %w[pending processing completed]).reject(&:unapplied?)
        live.sum(&:amount) >= order.amount_due_at_checkout
      end

      # The FINALIZE phase: the order-side completion workflow owns the
      # placement side effects; the two cart-side stamps follow.
      #
      # A cart spanning several sellers divides here rather than earlier: the
      # customer authorised one amount against one basket, so the money is
      # taken first and the bookkeeping follows it. A crash between the two
      # resumes like any other finalize failure.
      def finalize!(cart, order)
        @order = order
        step :complete_orders
        step :complete_cart
        step :mark_coupon_codes_used
      end

      # Places what the checkout produced, through the order-side workflow
      # that owns placement — including dividing the basket between sellers,
      # which an order raised from the admin needs just as much and which only
      # that workflow can give both of them.
      #
      # It answers with the group when the basket divided, and the first of
      # its children is the order this checkout carries on with. No child holds
      # the confirmation: the customer is confirmed from the group.
      def complete_orders
        # carts.complete.validate ran before the payment was taken; a veto now
        # would leave the customer charged for an order that never places.
        result = Spree.order_complete_workflow.call(order: order, payment_pending: payment_pending, validated: true)
        failure(cart, code: 'completion_failed', message: result.error) if result.failure?

        return unless result.value.is_a?(Spree::OrderGroup)

        @order_group = result.value
        @order = order_group.orders.order(:id).first
      end

      def complete_cart
        return if cart.completed?

        cart.update_columns(completed_at: Time.current, completing_at: nil)
      end

      def mark_coupon_codes_used
        Spree::CouponCode.where(order_id: order.id).unused.update_all(state: 1)
      end
    end
  end
end
