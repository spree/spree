module Spree
  module Payments
    # Captures an authorized payment at the gateway.
    #
    # Owns the flow end to end: the atomic claim, the gateway round trip
    # (an external_step, so it can never share a workflow-opened
    # transaction), the locked bookkeeping with its settled-concurrently
    # recheck, the partial-capture split, and the remainder's
    # re-authorization. Spree::Payment keeps only gateway mechanics —
    # gateway_options, handle_response, error translation.
    class Capture < Spree::Workflow
      include Spree::InstrumentsGatewayCalls

      hooks :validate, :before_capture, :after_capture

      # @param payment [Spree::Payment] a completed payment is a no-op
      # @param amount [BigDecimal, nil] in the currency's own units; nil
      #   captures in full, a smaller amount splits the remainder into a new
      #   pending payment. An Integer is read as hundredths of the currency,
      #   the pre-6.0 contract (deprecated, removed in 6.5).
      def perform(payment:, amount: nil)
        super
        @amount_requested = !amount.nil?
        @amount = capture_amount(amount)

        step :ensure_capturable
        step :ensure_within_payment_amount
        step :ensure_within_amount_owed
        # Veto point — fraud holds, manual review. Before any money moves.
        run_hooks :validate
        run_hooks :before_capture
        external_step :authorize_first

        # Claiming before the gateway call is what makes a stale instance
        # harmless: a payment another writer already settled refuses the
        # claim, and the capture reports success without touching the
        # gateway or recording a second capture event.
        step :claim

        external_step :capture_at_gateway
        step :record_capture
        external_step :authorize_remainder

        run_hooks :after_capture
        # A requested capture is confirmed by the provider's webhook, which
        # publishes payment.captured then.
        payment.publish_event(response.requested? ? 'payment.capture_requested' : 'payment.captured')
        success(payment.reload)
      end

      private

      attr_reader :response, :remainder

      def capture_amount(amount)
        return payment.amount if amount.nil?
        return Spree::Money::Rounding.to_currency(amount, payment.currency) unless amount.is_a?(Integer)

        Spree::Deprecation.warn(
          'Passing an Integer amount to the payment capture workflow is deprecated and is read as hundredths of ' \
          'the currency. Pass the amount in the currency\'s own units as a BigDecimal; removed in Spree 6.3.'
        )
        Spree::Money::Rounding.from_hundredths(amount)
      end

      # An already-captured payment returns success rather than failing:
      # capture is naturally idempotent and double-submitted admin actions
      # must not surface as errors. A failed payment is capturable — the
      # failure may have been a gateway outage, and retrying is running
      # this workflow again.
      def ensure_capturable
        halt!(payment) if payment.completed?
        failure(payment, I18n.t('spree.payment_requested_awaiting_provider')) if payment.requested?
        failure(payment, :payment_not_capturable) unless payment_method_allows_capture?
        return if payment.pending? || payment.checkout? || payment.processing? || payment.failed?

        failure(payment, :payment_not_capturable)
      end

      # Asked only of a pending or checkout payment, the statuses methods' can_capture? answers for, so a failed one stays retryable.
      def payment_method_allows_capture?
        return true unless payment.status.in?(Spree::Payment::CAPTURABLE_STATUSES)

        gateway = payment.payment_method
        !gateway.respond_to?(:can_capture?) || gateway.can_capture?(payment)
      end

      # A capture takes some or all of what was authorized, never more: a
      # gateway may let a larger figure through, and the books would then
      # carry a capture the authorization never covered. Nor nothing, or less
      # than nothing — every caller gets the same rule, not only the API.
      def ensure_within_payment_amount
        failure(payment, :capture_amount_not_positive) unless @amount.positive?
        return if @amount <= payment.amount

        failure(payment, :capture_exceeds_payment_amount)
      end

      # Other payments on the order may have captured some of its total
      # already, or the order total may have dropped since this payment was
      # authorized; this one may take only what is left owing.
      def ensure_within_amount_owed
        # Another request may have captured this payment since it was loaded:
        # that is a success, whatever is owed now.
        halt!(payment) if refresh_from_row == 'completed'

        limit_to_amount_owed(payment.amount_owed_by_order(including_in_flight: false))
      end

      # The owed check again, under the order's row lock and together with
      # the claim. A payment being charged sits in processing until it is
      # recorded, and here it counts as taken: of two captures racing on one
      # order, the second reads after the first has claimed, so both cannot
      # pass a check made before either moved money.
      #
      # The row is read again here, with its amount: a processing run may have
      # resized this payment since it was loaded, and the claim reserves the
      # row's amount, so the capture must not take more than that.
      def claim
        outcome = with_order_lock do
          next false if refresh_from_row == 'completed'

          refusal = amount_within_payment_refusal ||
                    amount_owed_refusal(payment.amount_owed_by_order(including_in_flight: false, including_processing: true))
          next refusal if refusal

          payment.started_processing!
        end
        failure(payment, outcome) if outcome.is_a?(String)
        halt!(payment) unless outcome
      rescue Spree::Core::GatewayError => error
        failure(payment, error.message)
      end

      # Reads the status and amount another run may have written since this
      # instance was loaded. Deliberately not a reload, which would discard the
      # in-memory source (card numbers never persist).
      def refresh_from_row
        return payment.status unless payment.persisted?

        status, amount = Spree::Payment.unscoped.where(id: payment.id).pick(:status, :amount)
        payment.amount = amount
        payment.clear_attribute_changes(%i[amount])
        status
      end

      # The payment's own amount may have shrunk since the early check. An
      # amount the caller asked for is then refused; with none asked for, the
      # capture shrinks with it.
      def amount_within_payment_refusal
        return if @amount <= payment.amount
        return I18n.t('spree.capture_exceeds_payment_amount') if @amount_requested

        @amount = payment.amount
        nil
      end

      def limit_to_amount_owed(owed)
        refusal = amount_owed_refusal(owed)
        failure(payment, refusal) if refusal
      end

      # An amount the caller asked for is refused when it exceeds what is
      # owed. With no amount asked for — the dashboard's capture — the capture
      # shrinks to what is owed, and record_capture splits off the rest of the
      # authorization, which authorize_remainder then releases. Returns the
      # refusal message, or nil.
      def amount_owed_refusal(owed)
        return if owed.nil? || @amount <= owed
        return I18n.t('spree.order_payment_already_covered') if !@amount_requested && !owed.positive?

        unless @amount_requested
          @amount = owed
          return
        end

        I18n.t('spree.capture_exceeds_amount_owed', amount: Spree::Money.new(owed, currency: payment.currency).to_s)
      end

      def with_order_lock(&)
        payment.order_id ? payment.owner.with_lock(&) : yield
      end

      # A payment staff added with a saved card to an order already placed has
      # never been to the gateway, so there is nothing to capture yet. Nor has
      # one whose charge was declined or never answered: some gateways keep
      # their own reference on it, so it is told apart as staff's Authorize
      # tells it, never asked for a capture and backed by no checkout session.
      #
      # Capturing it in full charges it as checkout would: a method that
      # captures at checkout purchases it in one call, which is also how a
      # gateway that keys its requests finds its first answer to an unanswered
      # purchase. A partial capture authorizes it first.
      def authorize_first
        return unless payment.payment_method&.source_required?
        return if payment.response_code.present? && !(payment.failed? && payment.can_authorize?)

        action = @amount == payment.amount ? nil : :authorize
        result = Spree.payment_process_workflow.call(payment: payment, action: action)
        return failure(payment, result.error.value.to_s) if result.failure?

        # A purchase settled it, or left it waiting on the provider's capture.
        halt!(payment) if payment.reload.status.in?(Spree::Payment::SETTLED_OR_WAITING_STATUSES)
      end

      def capture_at_gateway
        @response = payment.protect_from_connection_error do
          instrument_gateway_call(:capture, payment.payment_method, record_only: payment.record_only?) do
            payment.payment_method.capture(
              payment.payment_method.gateway_amount(@amount, payment.currency), payment.response_code, payment.gateway_options
            )
          end
        end

        # A failed response writes no money records, so it needs no lock —
        # handle_response records the failure and raises.
        payment.handle_response(@response, :complete) unless @response.success?
      rescue Spree::Core::GatewayError => error
        # A capture the gateway refused shows the payment was authorized: its
        # next capture is asked of that authorization, not of a new one. An
        # unknown outcome says nothing either way.
        payment.capture_events.create!(amount: @amount, status: 'failed') unless error.is_a?(Spree::Core::AmbiguousGatewayError)
        fail_refused_payment(payment, error)
        record_gateway_refusal(payment, error, @response)
        failure(payment, error.message)
      end

      # Locked because the webhook settling the same payment races this
      # request. The DB recheck — deliberately not a reload, which would
      # discard the in-memory source (card numbers never persist) — makes
      # the capture event exactly-once: a payment no longer `processing` was
      # moved by settlement, a provider outcome or another capture, and is
      # not reopened.
      def record_capture
        already_captured = false
        payment.owner.with_lock do
          if Spree::Payment.where(id: payment.id).where.not(status: 'processing').exists?
            already_captured = true
          elsif response.requested?
            # The provider accepted the capture and answers by webhook: no
            # remainder and no completion until it does.
            payment.capture_events.create!(amount: @amount, status: 'requested', transaction_id: response.reference)
            payment.update!(status: 'requested')
          else
            payment.capture_events.create!(amount: @amount, status: 'completed')
            # Split before completing, so payment.completed publishes with
            # the captured amount and the order recomputes from correct rows.
            @remainder = payment.split_uncaptured_amount
            payment.handle_response(@response, :complete)
          end
        end
        halt!(payment) if already_captured
      end

      # The remainder's authorization is its own network call, so it stays
      # outside the lock.
      def authorize_remainder
        return if remainder.blank?
        # Holding more than the order still owes would only keep the
        # customer's money tied up.
        return unless remainder.trim_remainder_to_amount_owed!

        result = Spree.payment_process_workflow.call(payment: remainder, action: :authorize)
        failure(remainder, result.error.value.to_s) if result.failure?
      end
    end
  end
end
