module Spree
  module SellerTransfers
    # Asks the provider again about earnings it could not be asked about before.
    #
    # A seller who ships while their payout account is still being verified has
    # earned all the same, so the ledger records the row and leaves it pending.
    # So does a seller whose provider simply refused the call. Either way the
    # money is owed, and no settlement will find it: a sweep collects confirmed
    # earnings, and these are not confirmed.
    #
    # Two callers, for the two ways a row gets here. A seller becoming payable
    # runs it at once, because that is the moment the answer changed. Everyone
    # else is reached by {ExecutePendingDueJob} on a schedule — without it, a
    # seller who was payable all along would never see a refused earning tried
    # again, since nothing about them ever changes to prompt it.
    #
    # Reversals are retried the same way: a provider that pulls money back can
    # refuse too, and one cannot be pulled back before its earning was sent.
    #
    # It takes the retryable rows — never sent, or refused outright. A transfer
    # whose outcome the provider could not report is left alone: asking again
    # is precisely how the same money moves twice, and only a person can say
    # what actually happened.
    class ExecutePendingJob < ::Spree::BaseJob
      queue_as Spree.queues.payouts

      # One run per seller at a time, so two cannot ask the provider about the
      # same row at once. Solid Queue only; on any backend each row is read
      # again before its call. The duration only has to outlive one run.
      limits_concurrency to: 1, key: ->(seller_id) { seller_id }, duration: 15.minutes if respond_to?(:limits_concurrency)

      # @param seller_id [Integer]
      def perform(seller_id)
        seller = Spree::Seller.find_by(id: seller_id)
        return if seller.nil?

        Spree::Current.store = seller.store
        finish_earlier_refunds(seller)
        send_earnings(seller) if seller.payouts_enabled?

        # Never through `transfer!`: a reversal's amount is negative, and the
        # amount sent is its absolute value, so it would pay the seller the
        # money it exists to take back. Through the provider that made the
        # earning, which is not necessarily the store's current one. And for
        # every seller, payable or not — a seller suspended after a wave of
        # refunds is exactly the one whose money must come back.
        each_awaiting(seller.seller_transfers.reversals_awaiting_provider) do |reversal|
          execute(reversal) { reversal.payout_provider_instance.reverse!(reversal) }
        end
      end

      private

      # An earning whose workflow stopped before it took back what was
      # refunded earlier. The workflow finishes that for an earning that
      # exists, and only then is the earning sent below.
      def finish_earlier_refunds(seller)
        seller.seller_transfers.owing_earlier_refunds.includes(:order).find_each do |earning|
          Spree.seller_transfer_create_workflow.call(order: earning.order)
        rescue StandardError => e
          Rails.error.report(e, handled: true, context: { seller_transfer_id: earning.id }, source: 'spree.core')
        end
      end

      # Before the reversals, so a reversal waiting on its earning finds it sent.
      def send_earnings(seller)
        provider = seller.store.payout_provider_instance

        each_awaiting(seller.seller_transfers.awaiting_provider) do |transfer|
          execute(transfer) do
            name_sender(transfer, provider)
            provider.transfer!(transfer)
          end
        end
      end

      # Each row is read again as its turn comes. A run can take minutes, and
      # another may have sent a row, parked it or given it another provider
      # since this one listed them.
      def each_awaiting(transfers)
        transfers.select(:id).find_each do |listed|
          transfer = transfers.find_by(id: listed.id)
          yield transfer if transfer
        end
      end

      # A reversal is asked of the provider its earning names. An earning
      # written while the store used another provider is sent by today's, so
      # it and its reversals name today's before the call.
      #
      # Nothing was sent before now, so a reversal the earlier provider marked
      # done took nothing back: it waits again, for today's provider to take
      # it from what is sent. One a settlement has claimed was settled there,
      # and one nobody can account for waits for a person, so both stay.
      def name_sender(transfer, provider)
        name = provider.class.provider_key
        return if transfer.provider == name

        Spree::SellerTransfer.transaction do
          transfer.update!(provider: name)
          transfer.reversals.where(payout_id: nil, status: %w[pending processing completed]).
            update_all(provider: name, status: 'pending', updated_at: Time.current)
        end
      end

      def execute(transfer)
        yield
      rescue Spree::Core::AmbiguousGatewayError => e
        # The money may already have moved, so this row must not be offered
        # again: left retryable, the next run would move it a second time,
        # and an idempotency key stops that only while the provider still
        # holds its record.
        #
        # Only on a row still waiting. A refund's own workflow can ask about
        # the same reversal, and what it recorded while this call was out is
        # the answer.
        Spree::SellerTransfer.retryable.where(id: transfer.id).update_all(status: 'unresolved', updated_at: Time.current)
        Rails.error.report(e, handled: true, context: { seller_transfer_id: transfer.id }, source: 'spree.core')
      rescue StandardError => e
        # A refusal — the money did not move. One stuck row must not stop the
        # rest, and it stays retryable for the next run.
        Rails.error.report(e, handled: true, context: { seller_transfer_id: transfer.id }, source: 'spree.core')
      end
    end
  end
end
