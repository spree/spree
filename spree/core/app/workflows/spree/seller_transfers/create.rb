module Spree
  module SellerTransfers
    # Credits a seller for one order whose goods have gone out.
    #
    # The first level of the ledger. What the seller earned is their sale less
    # what the marketplace charged them, and it is **payment-source-agnostic**:
    # store credit and gift cards are how the customer paid, which is the
    # platform's funding concern. The seller is owed their cut either way.
    #
    # Money a return, claim or exchange already gave back on the order — as a
    # refund or as store credit — is taken off as a reversal the moment the
    # earning is written, the same row it would have written had the earning
    # existed. Keyed on the refund or the credit, so a later delivery of its
    # event cannot take it twice. Other refunds stay out: an order edit lowers
    # the order total the earning is worked out from, so taking its refund
    # off as well would charge the seller twice.
    #
    # Idempotent by the unique index on `(order_id) WHERE kind = 'earning'` —
    # the fulfillment event can fire more than once (it is dual-emitted under a
    # legacy name until 6.5), and a re-fired event must find the earning
    # that exists rather than credit the seller twice.
    class Create < Spree::Workflow
      hooks :validate, :after_create

      attr_reader :seller_transfer

      # Money a return, claim or exchange already gave back on an order, taken
      # off its earning. Also run by the retry job before it sends an earning,
      # in case the run that wrote the earning stopped before this.
      #
      # @param order [Spree::Order]
      # @return [Spree::ServiceModule::Result, nil] the first reversal that
      #   failed, so the caller holds the earning back; nil when none did
      def self.reverse_money_already_given_back(order)
        # The same refunds the reversal listener takes back, and no others.
        refunds = order.refunds.for_returned_items.includes(:payment).order(:id).
                  select { |refund| refund.completed? && !refund.payment.unapplied? }
        causes = refunds.map { |refund| { amount: refund.amount, refund: refund } } +
                 order.store_credit_refunds.order(:id).map { |credit| { amount: credit.amount, store_credit: credit } }

        causes.each do |cause|
          result = Spree.seller_transfer_reverse_workflow.call(order: order, **cause)
          return result if result.failure?
        end
        nil
      end

      # @param order [Spree::Order] the seller's order, fully fulfilled
      # @return [Spree::ServiceModule::Result] value is the Spree::SellerTransfer,
      #   or the order when there is nothing to credit
      def perform(order:)
        super

        step :ensure_creditable
        step :replay_existing
        run_hooks :validate

        step :build_transfer
        step :reverse_money_already_given_back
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

      def replay_existing
        existing = Spree::SellerTransfer.earnings.find_by(order_id: order.id)
        return unless existing

        # A run that stopped after the earning was written still owes these.
        refused = reverse_money_already_given_back
        return refused if refused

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
          status: 'pending'
        )
      rescue ActiveRecord::RecordNotUnique
        # Another delivery of the same event got there first; the unique index
        # is what makes that safe, and its winner is the answer.
        halt!(Spree::SellerTransfer.earnings.find_by!(order_id: order.id))
      end

      # Before the earning is sent, so the reversal waits for it at a provider
      # that moves money and is sent after it.
      def reverse_money_already_given_back
        self.class.reverse_money_already_given_back(order)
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
