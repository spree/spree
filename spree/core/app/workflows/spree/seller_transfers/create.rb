module Spree
  module SellerTransfers
    # Credits a seller for one order whose goods have gone out.
    #
    # The first level of the ledger. What the seller earned is their sale less
    # what the marketplace charged them, and it is **payment-source-agnostic**:
    # store credit and gift cards are how the customer paid, which is the
    # platform's funding concern. The seller is owed their cut either way.
    #
    # Idempotent by the unique index on `(order_id) WHERE kind = 'earning'` —
    # the fulfillment event can fire more than once (it is dual-emitted under a
    # legacy name until 6.5), and a re-fired event must find the earning
    # that exists rather than credit the seller twice.
    class Create < Spree::Workflow
      hooks :validate, :after_create

      attr_reader :seller_transfer

      # @param order [Spree::Order] the seller's order, fully fulfilled
      # @return [Spree::ServiceModule::Result] value is the Spree::SellerTransfer,
      #   or the order when there is nothing to credit
      def perform(order:)
        super

        step :replay_existing
        step :ensure_creditable
        run_hooks :validate

        step :build_transfer
        step :reverse_earlier_refunds
        external_step :execute_transfer
        run_hooks :after_create

        success(seller_transfer)
      end

      private

      # A first-party order earns nobody anything — the money is already the
      # operator's. Nor does an order whose goods have not all gone out, or one
      # with no goods at all: `fully_fulfilled?` answers true for an order with
      # no fulfillments, since none of nothing is outstanding.
      def ensure_creditable
        halt!(order) if order.seller_id.blank?
        halt!(order) if order.fulfillments.empty?
        halt!(order) unless order.fully_fulfilled?
      end

      # Before anything else, so an earning whose run stopped part-way is
      # finished whatever has happened to its order since.
      def replay_existing
        existing = Spree::SellerTransfer.earnings.find_by(order_id: order.id)
        return if existing.nil?

        if existing.earlier_refunds_pending?
          @seller_transfer = existing
          reverse_earlier_refunds
        end
        halt!(existing)
      end

      def build_transfer
        @seller_transfer = Spree::SellerTransfer.create!(
          store: order.seller.store,
          seller: order.seller,
          order: order,
          amount: earned_amount,
          currency: order.currency,
          kind: 'earning',
          provider: provider_name,
          status: 'pending',
          earlier_refunds_pending: true
        )
      rescue ActiveRecord::RecordNotUnique
        # Another delivery of the same event got there first; the unique index
        # is what makes that safe, and its winner is the answer.
        halt!(Spree::SellerTransfer.earnings.find_by!(order_id: order.id))
      end

      # Money given back for goods before this earning was written took nothing
      # from the seller, because there was nothing to take it from: a return on
      # the first of two parcels, or a refund heard before this ran. Only what
      # came back for goods. Any other refund made that early names nothing,
      # and one that settled an order edit is already out of the order's total.
      # Each reversal is keyed on its refund or credit, so one the reversal
      # subscriber also hears is taken once.
      #
      # Owed only by an earning this workflow wrote, which says so on its row
      # until the step has finished. A run that stopped part-way is finished
      # by the next delivery of the event or by `ExecutePendingJob`, and the
      # earning is not sent to the provider before then. An earning written
      # before 6.2 never owed it: it settled with the seller without this.
      #
      # A reversal that a `validate` hook turns down is not taken, here as
      # when the reversal subscriber hears it, so it does not hold the earning.
      def reverse_earlier_refunds
        order.refunds.for_returned_items.includes(:payment).each do |refund|
          next if !refund.completed? || refund.payment.unapplied?

          Spree.seller_transfer_reverse_workflow.call(order: order, amount: refund.amount, refund: refund)
        end
        Spree::StoreCredit.where(refunded_order: order).find_each do |store_credit|
          Spree.seller_transfer_reverse_workflow.call(order: order, amount: store_credit.amount, store_credit: store_credit)
        end
        seller_transfer.update!(earlier_refunds_pending: false)
      end

      # Outside any transaction: a provider that moves money makes a network
      # call here, and a row lock must not be held across it.
      def execute_transfer
        # A seller the provider cannot pay yet keeps the earning as a pending
        # row. Verification can take days, and an account can lose the
        # capability again — either way the money is owed, and
        # `SellerTransfers::ExecutePendingJob` sends it once they are payable,
        # or on its next scheduled run if that moment went unseen.
        return unless order.seller.payouts_enabled?

        provider.transfer!(seller_transfer)
      rescue Spree::Core::AmbiguousGatewayError => e
        # Nobody knows whether the money moved, so nothing may send it again:
        # the retry job takes `pending` and `processing` rows, and an
        # idempotency key only covers a retry while the provider keeps its
        # record. Parked where no automatic attempt reaches it, for an
        # operator to resolve against the provider's own books.
        seller_transfer.update!(status: 'unresolved')
        Rails.error.report(e, handled: true, context: { seller_transfer_id: seller_transfer.id },
                              source: 'spree.core')
        failure(seller_transfer, e.message)
      rescue StandardError => e
        # A definite refusal — the money did not move, so the earning is still
        # owed and the retry job picks it up.
        seller_transfer.update!(status: 'processing')
        Rails.error.report(e, handled: true, context: { seller_transfer_id: seller_transfer.id },
                              source: 'spree.core')
        failure(seller_transfer, e.message)
      end

      # What the seller earned: their sale, less the marketplace's commission
      # including the VAT charged on it — the platform invoices the seller for
      # both, and the seller reclaims that VAT as input tax.
      #
      # A platform-remitted seller does not receive the consumer tax either,
      # since the marketplace files it (Decision 9).
      def earned_amount
        base = order.total.to_d
        # Both halves of the consumer tax, because a market decides which one
        # it uses: added on top where prices are quoted net, folded into the
        # price where they are quoted gross. A marketplace that remits the tax
        # and only subtracts the added half pays a tax-inclusive seller the VAT
        # as well as paying it to the tax authority.
        base -= order.tax_total.to_d if order.seller.tax_remittance == 'platform'

        # Summed from the rows rather than read off order.commission_total:
        # the column is a reporting figure refreshed when commission is
        # charged, and money leaving the platform is settled against the
        # settlement records themselves.
        [base - order.commission_lines.sum(:total).to_d, 0].max
      end

      def provider
        @provider ||= order.store.payout_provider_instance
      end

      def provider_name
        provider.class.provider_key
      end
    end
  end
end
