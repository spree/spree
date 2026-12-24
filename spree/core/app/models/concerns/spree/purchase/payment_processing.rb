module Spree
  module Purchase
    # Payment processing shared by Spree::Cart and Spree::Order.
    module PaymentProcessing
      # Processes any pending payments, recording a gateway failure on
      # +errors+. The completion workflows check whether payments actually
      # cover the total rather than trusting the return value.
      #
      # Deliberately not locked: holding the order's row lock across gateway
      # round trips is what the workflow external_step boundary exists to
      # prevent. Concurrent processing of the same payment is guarded twice —
      # the workflow's atomic claim refuses a payment another writer settled,
      # and the gateway idempotency key (spree-<payment.number>) makes a
      # duplicate charge a no-op at the provider.
      def process_payments!
        # with_lock used to reload the record as a side effect; callers create
        # payments right before processing, so the association must refresh.
        payments.reset
        process_payments_with(nil)
      end

      def authorize_payments!
        process_payments_with(:authorize)
      end

      def capture_payments!
        process_payments_with(:purchase)
      end

      def pending_payments
        payments.pending
      end

      # Active front-end payment methods available for this record. Store
      # credit is never one of them: it is applied through its own endpoint
      # before the buyer chooses how to pay the rest.
      #
      # @return [Array<Spree::PaymentMethod>]
      def payment_methods
        eligible = store.payment_methods.active.storefront_visible.includes(:payment_method_rules).select do |payment_method|
          !payment_method.store_credit? && payment_method.eligible_for_order?(self)
        end
        offered_to_agents = eligible.select { |payment_method| payment_method.offered_agent_payment_handlers.any? }
        offered_to_agents.each(&:withhold_agent_payment_handlers) if offered_to_agents.any? && !agent_payable?
        eligible
      end

      # Whether a shopper's AI agent may pay for this purchase. One that would
      # be divided between sellers is paid on the store's own checkout. Read
      # from the variants, as completing the purchase does, because a seller
      # can change after the item was added.
      #
      # @return [Boolean]
      def agent_payable?
        line_items_with_variants(variant: :product).map { |line_item| line_item.variant&.resolved_seller_id }.uniq.size <= 1
      end

      # Free checkouts have no money to collect.
      #
      # @return [Boolean]
      def payment_required?
        total.to_d.positive?
      end

      # Whether a confirm/review pass is expected before completion —
      # computed from data only.
      #
      # @return [Boolean]
      def confirmation_required?
        Spree::StorePreferences.read(store, :always_include_confirm_step) ||
          valid_payments.filter_map(&:payment_method).any?(&:confirmation_required?)
      end

      def unprocessed_payments
        payments.select(&:checkout?)
      end

      # What completed payments Spree is returning still add to payment_total
      # until their refund lands. They pay for nothing, so a replacement can be
      # taken and charged meanwhile.
      #
      # @return [BigDecimal]
      def returning_payment_total
        return BigDecimal('0') unless persisted?

        payments.where(status: 'completed').select(&:unapplied?).sum(BigDecimal('0'), &:amount)
      end

      # What is still owed once every live payment is counted, settled or not —
      # the amount a new payment should be for. Never negative.
      #
      # @return [BigDecimal]
      def amount_left_to_pay
        [outstanding_balance - valid_payments.reject { |payment| payment.status == 'completed' }.sum(BigDecimal('0'), &:amount), BigDecimal('0')].max
      end

      private

      # On a list the association batches across the page, so the loaded rows
      # are filtered rather than queried through `valid` once per record.
      def valid_payments
        read_association_in_memory?(:payments) ? payments.reject(&:has_invalid_status?) : payments.valid
      end

      def process_payments_with(action)
        # Don't run if there is nothing to pay. Read from the database, not
        # the in-memory attribute: settlements land through the order status
        # subscriber, which holds its own instance of this record, so the
        # attribute here goes stale as soon as anything settles. Only that
        # column is read — reloading the whole record would discard in-memory
        # state the caller set.
        return if settled_payment_total >= total
        # Don't run if there are authorized payments
        return if pending_payments.any? && unprocessed_payments.empty?
        # Never complete without a successfully processed payment.
        raise Spree::Core::GatewayError, I18n.t('spree.no_payment_found') if unprocessed_payments.empty?

        unprocessed_payments.each do |payment|
          break if settled_payment_total >= total
          # An order can carry several live payments; once those processed
          # so far cover it, net of refunds, the rest are left uncharged.
          break if is_a?(Spree::Order) && payment.amount_owed_by_order(including_in_flight: true)&.zero?

          result = Spree.payment_process_workflow.call(payment: payment, action: action)
          raise Spree::Core::GatewayError, result.error.value.to_s if result.failure?
        end
      rescue Spree::Core::GatewayError => e
        errors.add(:base, e.message)
        false
      end

      # @return [BigDecimal] payment_total as it stands in the database
      def settled_payment_total
        settled = persisted? ? self.class.where(id: id).pick(:payment_total).to_d : payment_total.to_d
        settled - returning_payment_total
      end
    end
  end
end
