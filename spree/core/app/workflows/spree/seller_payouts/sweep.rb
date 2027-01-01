module Spree
  module SellerPayouts
    # Settles what a seller has accrued in one currency.
    #
    # The second level of the ledger. It gathers every earning that has been
    # confirmed and not yet settled, batches them into one payout, and asks the
    # provider to send it. A settlement therefore names exactly which orders it
    # covered, which is what a seller needs to reconcile a deposit.
    #
    # **The stamp is the claim.** Creating the payout and marking its transfers
    # with its id happen in one transaction, and a sweep only ever looks at
    # transfers with no payout — so a batch can never be swept twice, and a
    # re-run after a crash finds nothing left to take.
    #
    # A refused send releases them again, because a payout is created here and
    # nowhere else: transfers left stamped to a failed one would be invisible
    # to every later sweep while the balance still reported them owed. The
    # next sweep is the retry.
    #
    # A send whose outcome nobody knows is the exception, and keeps them. The
    # money may already have gone, so releasing them is how the same earnings
    # get sent twice — they wait with the settlement until it resolves.
    class Sweep < Spree::Workflow
      hooks :validate, :after_sweep

      attr_reader :payout

      # @param seller [Spree::Seller]
      # @param currency [String] settled per currency, since nothing is ever
      #   converted
      # @return [Spree::ServiceModule::Result] value is the payout, or the
      #   seller when there was nothing to settle
      def perform(seller:, currency:)
        super

        step :ensure_payable
        external_step :resolve_available_payout
        step :collect_transfers
        step :ensure_worth_sending
        run_hooks :validate

        step :claim_transfers
        external_step :execute_payout
        run_hooks :after_sweep

        success(payout)
      end

      private

      # A provider that moves money cannot pay a seller it has no account for.
      # The earnings simply stay unsettled until one exists — they are not
      # lost, and the next sweep will find them.
      def ensure_payable
        halt!(seller) unless seller.payouts_enabled?
      end

      # What a seller has earned and what their account can send are different
      # figures — money credited on fulfilment is only payable once the
      # customer's payment settles. Asked before anything is claimed, so a
      # provider that refuses to answer costs a period rather than a payout.
      def resolve_available_payout
        @available = provider.available_payout(seller, currency)
      rescue StandardError => e
        # A refusal rather than a halt: halting reads as "nothing to settle",
        # which is what an operator pressing Settle would be told while the
        # provider was simply unreachable.
        Rails.error.report(e, handled: true, context: { seller_id: seller.id, currency: currency }, source: 'spree.core')
        failure(seller, e.message)
      end

      # Selected and summed on what the seller's account holds, not on what the
      # sale was priced in: a cross-border account settles in its own currency,
      # and that is the only figure a payout can move.
      def collect_transfers
        rows = seller.seller_transfers.unsettled.settling_in(currency).order(:created_at, :id).to_a
        halt!(seller) if rows.empty?

        @transfers = payable_within(rows)
        halt!(seller) if @transfers.empty?

        @amount = @transfers.sum(&:settlement_amount)
      end

      # Every reversal counts, whatever is available: it is money already taken
      # back, and leaving one out would settle earnings it cancels. Earnings
      # then join oldest first until the next one would not fit, so a payout
      # stays a contiguous period a seller can reconcile rather than a
      # selection made to hit a number.
      def payable_within(rows)
        return rows if @available.nil?

        reversals, earnings = rows.partition { |row| row.settlement_amount.negative? }
        running = reversals.sum(&:settlement_amount)

        reversals + earnings.take_while do |earning|
          fits = (running + earning.settlement_amount) <= @available
          running += earning.settlement_amount if fits
          fits
        end
      end

      # Below the threshold the balance carries to the next period rather than
      # being sent — a payout costs the marketplace a fee either way, and a
      # seller would rather have one meaningful deposit than five trivial ones.
      # A balance that has gone negative (reversals outrunning earnings) is
      # likewise left to be absorbed by what comes next.
      def ensure_worth_sending
        halt!(seller) if @amount <= 0
        halt!(seller) if @amount < seller.resolved_minimum_payout_amount
      end

      def claim_transfers
        worth_sending = ApplicationRecord.transaction(requires_new: true) do
          @payout = Spree::SellerPayout.create!(
            store: seller.store,
            seller: seller,
            amount: @amount,
            currency: currency,
            provider: provider_name,
            status: 'pending',
            period_start: @transfers.map(&:created_at).min,
            period_end: Time.current
          )

          # The claim. A concurrent sweep can only take rows this one has not,
          # so the same earning is never in two payouts. A row that stopped
          # being confirmed since it was counted is left as well: a reversal
          # handed to another provider waits for that provider again, and a
          # payout that took it would count money nobody has taken back.
          claimed = Spree::SellerTransfer.where(id: @transfers.map(&:id), payout_id: nil, status: 'completed').
                    update_all(payout_id: @payout.id, updated_at: Time.current)

          # Some of them were not there to take; the amount would be a lie,
          # so this payout takes only what it actually claimed.
          if claimed != @transfers.size
            restate_amount
            release_what_no_longer_fits
          end

          # The threshold was checked against what this sweep hoped to claim.
          # A restated payout can come to nothing or fall below the minimum,
          # and then it is not a settlement. Undone here, with its claims, so
          # a run that stops at any point leaves nothing a later sweep cannot
          # take.
          raise ActiveRecord::Rollback if @payout.amount <= 0 || @payout.amount < seller.resolved_minimum_payout_amount

          true
        end

        halt!(seller) unless worth_sending
      end

      # Both the figure and the period: a settlement whose window covers
      # earnings that ended up in a different payout answers the
      # reconciliation question wrongly, which is the only question the
      # period fields exist for.
      def restate_amount
        @payout.update!(
          amount: @payout.transfers_total,
          period_start: @payout.transfers.minimum(:created_at) || @payout.period_start
        )
      end

      # A reversal that was not there to take raises the figure, possibly
      # past what the provider said it can send. The newest earnings go back
      # until it fits, which is the choice the selection made to begin with.
      def release_what_no_longer_fits
        return if @available.nil?

        over = @payout.amount - @available
        released = @payout.transfers.earnings.order(created_at: :desc, id: :desc).take_while do |earning|
          past = over.positive?
          over -= earning.settlement_amount if past
          past
        end
        return if released.empty?

        Spree::SellerTransfer.where(id: released.map(&:id)).update_all(payout_id: nil, updated_at: Time.current)
        restate_amount
      end

      def execute_payout
        provider.pay!(payout)
      rescue Spree::Core::AmbiguousGatewayError => e
        # The provider could not say whether the money moved. Its earnings stay
        # claimed so no later sweep can send them again, and the row waits for
        # a person or a webhook to say which way it went.
        payout.unresolve!
        Rails.error.report(e, handled: true, context: { seller_payout_id: payout.id }, source: 'spree.core')
        failure(payout, e.message)
      rescue StandardError => e
        payout.fail!
        Rails.error.report(e, handled: true, context: { seller_payout_id: payout.id }, source: 'spree.core')
        failure(payout, e.message)
      end

      def provider
        @provider ||= seller.store.payout_provider_instance
      end

      def provider_name
        provider.class.provider_key
      end
    end
  end
end
