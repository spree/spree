module Spree
  module Claims
    # Makes a claim right: money back, a replacement shipment, or both.
    #
    # The resolution is an argument rather than something read off the record,
    # so the caller's intent is explicit at the call site and an admin can
    # decide at resolution time rather than at claim creation.
    class Resolve < Spree::Workflow
      include Spree::Refunds::OrderPayments
      include Spree::Refunds::TaxCredit
      include Spree::OrderChanges::Replacements

      hooks :validate, :before_settle, :after_resolve

      attr_reader :refunds, :fulfillments

      # @param claim [Spree::Claim] must be approved
      # @param resolution [String] one of Spree::Claim::RESOLUTIONS
      # @param refund_method [String] 'store_credit' or 'original_payment'
      # @param amount [BigDecimal, Numeric, nil] defaults to the claim total
      # @param replacement_line_item_ids [Array<Integer>, nil] which lines to
      #   replace. Nil keeps whatever was flagged when the claim was opened —
      #   the merchant usually decides what to send at resolution time, not
      #   when the customer first reported the problem.
      # @param resolver [Object, nil]
      def perform(claim:, resolution:, refund_method: 'store_credit', amount: nil,
                  replacement_line_item_ids: nil, resolver: nil)
        super

        @refunds = []
        @fulfillments = []
        step :ensure_resolvable
        step :resolve_amount if refunding?

        # The lock comes before the replacement flags and the tax rows are
        # rewritten, so a resolve refused as stale rolls both back and the
        # accepted one ships the lines it chose.
        ApplicationRecord.transaction do
          step :claim_for_settlement
          step :apply_replacement_selection unless replacement_line_item_ids.nil?
          run_hooks :validate
          step :settle_tax
          run_hooks :before_settle
          step :build_replacement_fulfillments if replacing?
          step :issue_store_credit if refunding? && internal_refund?
          step :mark_resolved, on_flow_failure: :reopen
        end

        external_step :refund_at_gateway if refunding? && !internal_refund?
        external_step :refund_tax if refunding?

        step :recalculate_order
        run_hooks :after_resolve
        claim.publish_event('claim.resolved', nil, { order_change_id: @order_change&.prefixed_id }.compact)
        success(claim.reload)
      end

      private

      def refunding?
        resolution.to_s.include?('refund')
      end

      def replacing?
        resolution.to_s.include?('replacement')
      end

      def internal_refund?
        refund_method.to_s == 'store_credit'
      end

      def ensure_resolvable
        failure(claim, :invalid_resolution) unless Spree::Claim::RESOLUTIONS.include?(resolution.to_s)
        if refunding? && !Spree::RefundMethods.valid?(refund_method)
          # :base, not :refund_method — it is a workflow argument, not an
          # attribute, and ActiveModel raises when an error names one that
          # does not exist on the record.
          claim.errors.add(:base, :invalid_refund_method,
                           message: I18n.t('spree.errors.messages.invalid_refund_method'))
          failure(claim)
        end
        failure(claim, :not_approved) unless claim.approved?
        # Asked up front so a refused replacement fails before anything is
        # locked or written.
        refusal = Spree::OrderChanges::Begin.refusal_for(claim.order) if replacing?
        failure(claim, refusal) if refusal
      end

      # Rewrites the credit rows for the money actually going back — each line's
      # share of it follows the refund agreed for that line — or clears them
      # when the claim is put right with a replacement alone.
      def settle_tax
        lines = claim.claim_line_items.to_a
        amounts = if refunding?
                    weights = lines.index_with(&:refund_amount)
                    weights = lines.index_with(&:paid_amount) if weights.values.sum.zero?
                    allocate_refund(@amount_to_refund, weights, claim.currency)
                  else
                    lines.index_with { 0.to_d }
                  end

        with_tax_provider(claim) { claim.settle_tax!(amounts: amounts) }
        @tax_amount = claim.credited_tax_total
      end

      def refund_tax
        file_tax_credit(claim, claim.claim_line_items.to_a, @amount_to_refund)
      end

      # A claim can never refund more than the customer paid for the affected
      # items, tax included.
      def resolve_amount
        @amount_to_refund = (amount || claim.refund_total).to_d
        ceiling = claim.claim_line_items.sum(&:paid_amount).to_d

        failure(claim, :nothing_to_refund) unless @amount_to_refund.positive?
        failure(claim, :refund_exceeds_paid) if @amount_to_refund > ceiling
        # The claim is marked resolved before the gateway refund runs.
        ensure_refundable_to_payments(order: claim.order, amount: @amount_to_refund, record: claim) unless internal_refund?
      end

      # Flags exactly the chosen lines, so resolving twice with different
      # choices cannot leave stale flags behind.
      def apply_replacement_selection
        chosen = Array(replacement_line_item_ids).map(&:to_s)

        claim.claim_line_items.each do |line|
          line.update!(send_replacement: chosen.include?(line.id.to_s))
        end
        claim.claim_line_items.reload
      end

      def build_replacement_fulfillments
        items = claim.replacement_line_items.map do |line|
          { variant: line.variant_to_send, quantity: line.quantity, line_item: line.line_item }
        end

        failure(claim, :nothing_to_replace) if items.empty?

        @fulfillments = ship_replacements(claim, items, requested_by: resolver)
      end

      def issue_store_credit
        @refunds = issue_refund_store_credit(
          order: claim.order,
          amount: @amount_to_refund,
          record: claim,
          memo: "Claim #{claim.number}",
          refunder: resolver
        )
      end

      def refund_at_gateway
        @refunds = refund_order_payments(
          order: claim.order,
          amount: @amount_to_refund,
          record: claim,
          refunder: resolver,
          tax_amount: @tax_amount
        )

        failure(claim, :no_refundable_payments) if @refunds.empty?
      rescue ActiveRecord::RecordInvalid => e
        # An unsaved refund row was refused before the gateway was asked —
        # a concurrent refund took the balance — so nothing moved.
        unless e.record.is_a?(Spree::Refund) && e.record.new_record?
          # Any other record can fail after the gateway accepted the credit.
          @refund_outcome_unknown = true
          raise
        end

        failure(claim, :refund_exceeds_paid)
      rescue StandardError
        # Raised mid-drain: whether the gateway moved the money is unknown.
        @refund_outcome_unknown = true
        raise
      end

      # Two resolves can both pass ensure_resolvable; only the first to lock
      # the row settles, so a declined refund can never reopen a claim another
      # resolve paid.
      def claim_for_settlement
        claim.lock!
        failure(claim, :not_approved) unless claim.approved?
      end

      def mark_resolved
        claim.update!(status: 'resolved', resolution: resolution, resolved_at: Time.current)
      end

      # A refund the gateway declined leaves the claim approved for another
      # attempt — unless a replacement went out, some of the money already
      # moved (store credit, or an earlier payment in the drain), or the
      # gateway never said whether it did (a timeout, an unreachable gateway),
      # any of which a second resolve would send again.
      def reopen
        return if @refund_outcome_unknown
        return if @fulfillments.any? || @refunds.any? || Spree::Refund.not_failed.exists?(originator: claim)

        claim.update!(status: 'approved', resolution: nil, resolved_at: nil)
      end

      def recalculate_order
        claim.order.recalculate_totals!
      end
    end
  end
end
