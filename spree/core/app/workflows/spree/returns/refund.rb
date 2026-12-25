module Spree
  module Returns
    # Gives the customer their money back.
    #
    # Not every refund is a network call. Store credit is an internal ledger
    # write, so it stays inside the transaction that marks the return
    # refunded; a gateway refund runs as an `external_step` after it. Sending
    # a pure database write outside the transaction would open a window where
    # a crash leaves a refunded return with no credit issued.
    class Refund < Spree::Workflow
      include Spree::Refunds::OrderPayments
      include Spree::Refunds::TaxCredit

      hooks :validate, :before_refund, :after_refund

      # Refunds created by this run — hook handlers read them.
      attr_reader :refunds

      # @param return_record [Spree::Return] must be received
      # @param amount [BigDecimal, Numeric, nil] defaults to what the return
      #   is still owed
      # @param refund_method [String] 'original_payment' or 'store_credit'
      # @param refunder [Object, nil] who is issuing it (see Spree.actor_classes)
      # @param payment [Spree::Payment, nil] refunds through this one payment
      #   rather than the order's payments oldest first; original_payment only
      # @param reason [Spree::RefundReason, nil] defaults to the store's
      #   return-processing reason
      def perform(return_record:, amount: nil, refund_method: 'original_payment', refunder: nil, payment: nil, reason: nil)
        super

        @refunds = []
        step :ensure_refundable
        step :resolve_amount

        run_hooks :validate
        run_hooks :before_refund

        # Nothing is owed (a free gift sent back), so the return closes
        # without a refund row, store credit or tax credit.
        if @amount_to_refund.zero?
          ApplicationRecord.transaction do
            step :claim_for_refund
            step :mark_refunded
          end
        elsif internal_refund?
          ApplicationRecord.transaction do
            step :claim_for_refund
            step :settle_tax, on_flow_failure: :restore_tax
            step :issue_store_credit
            step :mark_refunded
          end
        else
          # Marked refunded before the gateway is asked, so a second request
          # for the same return is refused rather than paid a second time —
          # without holding the row lock across the network call.
          ApplicationRecord.transaction do
            step :claim_for_refund
            step :settle_tax, on_flow_failure: :restore_tax
            step :mark_refunded, on_flow_failure: :reopen
          end
          external_step :refund_at_gateway
        end

        external_step :refund_tax unless @amount_to_refund.zero?
        step :cancel_returned_gift_cards
        run_hooks :after_refund
        return_record.publish_event('return.refunded')
        # A refund the provider answers later leaves this to its webhook.
        step :complete_refund unless @amount_to_refund.zero?
        success(return_record.reload)
      end

      private

      def complete_refund
        return_record.complete_refund!(refund_finished: true)
        reopen_if_refused_meanwhile
      end

      # The provider's webhook does not reopen a return while this workflow is
      # still running (a later refund of the drain may not be written yet), so
      # when it refused every refund before the run finished, the return is
      # received again here, with nothing given back.
      def reopen_if_refused_meanwhile
        return if internal_refund?

        ApplicationRecord.transaction do
          return_record.lock!
          # A newer refund has claimed the return since the webhook reopened it.
          next unless return_record.refunded? && return_record.refunded_at == @refunded_at
          next unless return_record.refund_completion.nil?
          next if return_record.refunded_total.positive?

          put_back_tax
          return_record.update!(status: 'received', refunded_at: nil)
        end
      end

      # Credits the returned items against the filed tax document, keyed to the
      # original supply date rather than today's — the rate that applied then is
      # the rate to credit back.
      #
      # Only lines that actually arrived are credited: a customer who announced
      # three items and sent two must not have tax credited on the third.
      #
      # The refunded amount goes with them, because it can be less than those
      # lines are worth — a restocking fee, or an agreed part-refund. Without it
      # a provider would credit the tax on goods whose value the merchant kept.
      # Reported rather than raised, as filing and voiding are: the money has
      # moved and the return is marked refunded by now, and `return.refunded`
      # follows — so raising failed a refund that had gone through, and lost the
      # event with it.
      def refund_tax
        received = return_record.return_line_items.select { |line| line.refund_amount.positive? }
        return if received.empty?

        file_tax_credit(return_record, received, @amount_to_refund)
      end

      # Rewrites the credit rows for what actually goes back — the units that
      # arrived, and of those only the part of their worth being refunded —
      # before any money moves, so the refund carries exactly the tax the rows
      # record.
      def settle_tax
        lines = return_record.return_line_items.to_a
        short = @amount_to_refund < return_record.refund_total
        amounts = allocate_refund(@amount_to_refund, lines.index_with(&:refund_amount), return_record.currency) if short

        with_tax_provider(return_record) { return_record.settle_tax!(amounts: amounts) }
        @tax_amount = return_record.credited_tax_total
      end

      # Puts the credit rows back to the whole of what arrived when the refund
      # fails, so a short amount that never went back is not left on record.
      # Once money has moved, or may have, the rows stay as the refund
      # recorded them.
      #
      # Called without {#with_tax_provider}: its failure signal is not a
      # StandardError, so it would escape the undo runner and replace the
      # failure being reported with an exception.
      def restore_tax
        return if @tax_restored
        return unless @amount_to_refund < return_record.refund_total
        return if money_may_have_moved?

        return_record.settle_tax!
      end

      # Reopens the return when the gateway gave nothing back, so it can be
      # refunded again. Not when money moved, or might have: a refund that
      # went through, or whose outcome is unknown, must not be paid twice.
      #
      # The tax rows are put back under the same lock, before the return is
      # received again: restored afterwards, they could overwrite the rows a
      # new refund of the reopened return had just written. A tax service
      # outage is reported rather than left to keep the return closed with
      # nothing refunded; the next refund rewrites the rows anyway.
      def reopen
        ApplicationRecord.transaction do
          return_record.lock!
          next if money_may_have_moved?

          put_back_tax if @amount_to_refund < return_record.refund_total
          return_record.update!(status: 'received', refunded_at: nil)
          @tax_restored = true
        end
      end

      def put_back_tax
        ApplicationRecord.transaction(requires_new: true) { return_record.settle_tax! }
      rescue Spree::Tax::ProviderError => e
        Rails.error.report(e, handled: true, context: tax_report_context(return_record), source: 'spree.post_sale')
      end

      # Locks the return and re-reads it, so a request admitted on a stale
      # copy — a second refund racing this one — is refused before it writes
      # anything.
      def claim_for_refund
        return_record.lock!
        failure(return_record, :not_received) unless return_record.received?
        failure(return_record, :refund_exceeds_balance) if @amount_to_refund > return_record.refundable_total.to_d

        @settled_ids = settled_ids
      end

      # The refunds and credits standing against this return. Read from the
      # database rather than {#refunds}, which stays empty when a drain across
      # several payments fails after its first refund committed.
      def settled_ids
        [
          Spree::Refund.not_failed.where(originator: return_record).ids.sort,
          Spree::StoreCredit.where(originator: return_record).ids.sort
        ]
      end

      def money_may_have_moved?
        @refund_outcome_unknown || settled_ids != @settled_ids
      end

      def internal_refund?
        refund_method.to_s == 'store_credit'
      end

      def ensure_refundable
        unless Spree::RefundMethods.valid?(refund_method)
          # :base, not :refund_method — it is a workflow argument, not an
          # attribute, and ActiveModel raises when an error names one that
          # does not exist on the record.
          return_record.errors.add(:base, :invalid_refund_method,
                           message: I18n.t('spree.errors.messages.invalid_refund_method'))
          failure(return_record)
        end
        failure(return_record, :not_received) unless return_record.received?
      end

      # Only what actually came back is refundable — a customer who sent two of
      # three items gets two items' worth. One figure serves as both the
      # default and the ceiling, so a caller naming an amount cannot ask for
      # more than a caller who names none would get. Zero is accepted only when
      # zero is owed, so a return the customer is owed money on cannot be
      # closed without paying them.
      def resolve_amount
        refundable = return_record.refundable_total.to_d
        @amount_to_refund = amount ? amount.to_d : refundable

        failure(return_record, :refund_amount_negative) if @amount_to_refund.negative?
        failure(return_record, :refund_amount_required) if @amount_to_refund.zero? && refundable.positive?
        failure(return_record, :refund_exceeds_balance) if @amount_to_refund > refundable
      end

      def issue_store_credit
        @refunds = issue_refund_store_credit(
          order: return_record.order,
          amount: @amount_to_refund,
          record: return_record,
          memo: "Return #{return_record.number}",
          refunder: refunder
        )
      end

      # Each refund row commits, then Refund#perform! credits it at the
      # gateway — explicitly, never from a callback.
      def refund_at_gateway
        @refunds = refund_order_payments(
          order: return_record.order,
          amount: @amount_to_refund,
          record: return_record,
          refunder: refunder,
          tax_amount: @tax_amount,
          payment: payment,
          reason: reason
        )

        failure(return_record, :no_refundable_payments) if @refunds.empty?
      rescue ActiveRecord::RecordInvalid => e
        # An unsaved refund row was refused before the gateway was asked — a
        # concurrent refund took the balance — so nothing moved.
        unless e.record.is_a?(Spree::Refund) && e.record.new_record?
          # Any other record can fail after the gateway accepted the credit.
          @refund_outcome_unknown = true
          raise
        end

        failure(return_record, :refund_exceeds_balance)
      rescue StandardError
        @refund_outcome_unknown = true
        raise
      end

      # A refunded gift card line takes its unused cards back with it, up to
      # the units returned. A card the recipient has spent from is left alone
      # and the refund still goes through, as on Shopify.
      #
      # Never more than the line's returns still owe: a return whose refund
      # the provider refused later is refunded again, and its first attempt
      # already took its cards. Such a return still counts, so the cards it
      # took are not charged to another return of the same line. A refund the
      # gateway accepted carries a transaction id; one refused at once never
      # reached this step.
      def cancel_returned_gift_cards
        return_record.return_line_items.includes(line_item: { variant: :product }).find_each do |return_line_item|
          line_item = return_line_item.line_item
          next unless line_item&.gift_card?

          # Locked so two returns of the line refunded together do not count the same card.
          line_item.with_lock do
            count = [return_line_item.credited_quantity, gift_cards_still_owed(line_item)].min
            next unless count.positive?

            line_item.gift_cards.where(status: 'active', amount_used: 0).limit(count).each do |gift_card|
              Spree.gift_card_cancel_workflow.call(gift_card: gift_card)
            end
          end
        end
      end

      def gift_cards_still_owed(line_item)
        accepted = Spree::Refund.where(originator_type: Spree::Return.name).where.not(transaction_id: [nil, '']).select(:originator_id)
        returns = Spree::Return.where(status: 'refunded').or(Spree::Return.where(id: accepted))
        returned = Spree::ReturnLineItem.where(line_item: line_item, return: returns).includes(:return).sum(&:credited_quantity)

        returned - line_item.gift_cards.where(status: 'canceled').count
      end

      def mark_refunded
        return_record.update!(status: 'refunded', refunded_at: Time.current)
        @refunded_at = return_record.refunded_at
      end
    end
  end
end
