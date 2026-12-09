# frozen_string_literal: true

module Spree
  module Refunds
    # Gives a post-sale workflow its two ways to put money back on an order:
    # back to what paid for it, or as store credit.
    #
    # Returns, claims and exchanges all owe the customer money for the same
    # reason — goods that are going back, or were never right — and all three
    # drained `order.payments` to pay it. That reads nothing on a marketplace
    # order: a split checkout takes one charge against the
    # {Spree::OrderGroup}, so a child order holds no payments of its own and
    # every one of the three failed with "no refundable payments" on the
    # orders a seller is most likely to be refunding.
    #
    # What a child order holds instead is a {Spree::PaymentSplit} per group
    # payment — its own authorised, captured and refunded share. Refunding
    # through the share is what keeps one seller's refund from spending a
    # sibling's captured money, and it is the same shape
    # {Spree::Orders::Cancel} already settles a canceled child order with.
    module OrderPayments
      extend ActiveSupport::Concern

      private

      # Puts `amount` back as store credit.
      #
      # Credit is its own ledger and writes no {Spree::Refund} row, so the
      # credit names the order it settles — without that the order could not
      # tell it had given anything back, and its payment status stayed `paid`
      # on money the customer had already been made whole for.
      #
      # @param order [Spree::Order] the order being put right
      # @param amount [BigDecimal] how much to give back
      # @param record [Spree::Return, Spree::Claim, Spree::Exchange] what asked
      #   for it; it originates the credit
      # @param memo [String] what the customer reads on the credit
      # @param refunder [Object, nil] whoever is issuing it
      # @return [Array<Spree::StoreCredit>] the one credit written, shaped like
      #   {#refund_order_payments} so both branches answer the same way
      def issue_refund_store_credit(order:, amount:, record:, memo:, refunder: nil)
        failure(record, :refund_exceeds_paid) if amount.to_d > refundable_balance(order)

        [
          Spree::StoreCredit.create!(
            store: record.store,
            customer: order.customer,
            refunded_order: order,
            amount: amount,
            currency: record.currency,
            created_by: refunder,
            originator: record,
            memo: memo
          )
        ]
      end

      # What the order can still give back, as store credit or to its
      # payments: what its payments can still refund, less credit already
      # issued against it. Credit writes no refund row, so without the second
      # half every return, claim and exchange on one order could each hand back
      # the full amount paid, and a refund to the card could follow a credit.
      #
      # The order row is locked first, so two settlements racing on one order
      # cannot both read the same headroom.
      #
      # @param order [Spree::Order]
      # @param shares [Hash{Spree::Payment => BigDecimal}, nil] already read
      # @return [BigDecimal]
      def refundable_balance(order, shares = nil)
        Spree::Order.lock.find(order.id)

        (shares || refundable_shares(order)).values.sum(0.to_d) -
          Spree::StoreCredit.where(refunded_order: order).sum(:amount).to_d
      end

      # Refuses up front what a refund to the order's payments cannot do, for
      # a workflow that marks its record settled before the gateway refund
      # runs: an order whose payment was only authorized has nothing to
      # refund to, and one whose credit already gave the money back has too
      # little. {#refund_order_payments} asks again when the money moves.
      #
      # @param order [Spree::Order]
      # @param amount [BigDecimal]
      # @param record [Spree::Claim, Spree::Exchange] carries the failure
      def ensure_refundable_to_payments(order:, amount:, record:)
        shares = refundable_shares(order)

        failure(record, :no_refundable_payments) if shares.empty?
        failure(record, :refund_exceeds_paid) if amount.to_d > refundable_balance(order, shares)
      end

      # Puts `amount` back on `order`, oldest payment first, until it is
      # covered.
      #
      # A split-tender order needs more than one refund, so this drains rather
      # than picking one payment; oldest first, which is the order the customer
      # paid in and the order both branches below read in.
      #
      # Every row goes through {Spree::Refunds::Create}, which owns the
      # row-locked balance check, the gateway credit, the declined-row
      # compensation, the refund hooks and the `payment.refunded` event — so
      # nothing here talks to a gateway itself.
      #
      # @param order [Spree::Order] the order being put right
      # @param amount [BigDecimal] how much to give back
      # @param record [Spree::Return, Spree::Claim, Spree::Exchange] what asked
      #   for the refund; it originates the rows and carries any failure
      # @param refunder [Object, nil] whoever is issuing it
      # @param tax_amount [BigDecimal] the tax inside +amount+, divided across
      #   the rows in proportion to what each refunds
      # @param payment [Spree::Payment, nil] refunds this one payment only,
      #   rather than draining the order's payments oldest first
      # @param reason [Spree::RefundReason, nil] defaults to the store's
      #   return-processing reason
      # @return [Array<Spree::Refund>] the refunds written, in drain order
      def refund_order_payments(order:, amount:, record:, refunder: nil, tax_amount: 0, payment: nil, reason: nil)
        remaining = amount.to_d
        tax_remaining = tax_amount.to_d
        refunds = []
        shares = refundable_shares(order)
        drawn = payment ? shares.slice(payment) : shares
        # With no payment to draw on the caller reports that instead. The
        # order's headroom is read across all its payments, since credit
        # already issued is not tied to any one of them; a named payment must
        # also cover the amount alone, or the drain would refund less.
        exceeds = remaining > refundable_balance(order, shares) || remaining > drawn.values.sum(0.to_d) if drawn.any?
        failure(record, :refund_exceeds_paid) if exceeds
        # Resolved once rather than per payment — but only once there is
        # something to refund, since it is a find_or_create_by and a run that
        # refunds nothing should leave no reason row behind.
        reason ||= Spree::RefundReason.return_processing_reason(record.store) if drawn.any?

        drawn.each do |share_payment, refundable|
          break unless remaining.positive?

          creditable = [refundable, remaining].min
          next unless creditable.positive?

          # The last row takes what is left, so the rows' tax adds up exactly.
          row_tax = if creditable == remaining
                      tax_remaining
                    else
                      Spree::Money::Rounding.to_currency(tax_amount.to_d * creditable / amount.to_d, order.currency)
                    end

          result = Spree.refund_create_workflow.call(
            payment: share_payment,
            amount: creditable,
            order: order,
            reason: reason,
            refunder: refunder,
            originator: record,
            tax_amount: row_tax
          )
          if result.failure?
            # A refund row that reached the gateway and came back neither
            # credited nor refused may have moved money all the same.
            @refund_outcome_unknown = true if result.value.is_a?(Spree::Refund) && !result.value.failed?
            # `failure` raises, so this ends the drain — the caller's own error
            # vocabulary decorates the 422.
            failure(record, result.error.value)
          end

          refunds << result.value
          remaining -= creditable
          tax_remaining -= row_tax
        end

        refunds
      end

      # What each of the order's completed payments can still give back to
      # *this* order.
      #
      # On an ordinary order that is the payment's own balance. On a child of
      # a split checkout it is that child's share: `credit_allowed` sums the
      # refunds of every child against the whole charge, so measuring one
      # seller's refund by it would let them draw on headroom their sibling's
      # sale is holding.
      #
      # Read once per run, so a workflow that checks before it settles does not
      # report a share caught mid-capture twice.
      #
      # @param order [Spree::Order]
      # @return [Hash{Spree::Payment => BigDecimal}]
      def refundable_shares(order)
        @refundable_shares ||= {}
        @refundable_shares[order.id] ||= read_refundable_shares(order)
      end

      def read_refundable_shares(order)
        unless order.grouped?
          return order.payments.completed.order(:created_at).
                 to_h { |payment| [payment, payment.credit_allowed.to_d] }
        end

        # One query for the whole run rather than one per share — this runs
        # ahead of a gateway round trip per payment, and there is no reason to
        # add N more of its own.
        # Every refund that has not failed, so one still requested keeps its
        # amount reserved.
        refunded = Spree::Refund.not_failed.where(order_id: order.id).group(:payment_id).sum(:amount)

        order.payment_splits.includes(:payment).order(:created_at).each_with_object({}) do |split, found|
          next unless split.payment&.completed?
          next if capture_in_flight?(order, split)

          found[split.payment] = split.captured_amount - refunded.fetch(split.payment_id, 0)
        end
      end

      # Whether a charge against this share is still in flight.
      #
      # A parcel reserves what it is about to draw before asking the gateway,
      # so a share can read captured while the charge is still landing.
      # Refunding through it would hand back money nobody has taken yet, so it
      # is reported for the operator rather than guessed at — the same call
      # {Spree::Orders::Cancel} makes when it meets one.
      #
      # @return [Boolean]
      def capture_in_flight?(order, split)
        return false unless split.capture_in_flight?

        Rails.error.report(
          Spree::Core::GatewayError.new('Payment share is mid-capture; refund left it for manual settlement'),
          handled: true,
          context: { order_id: order.id, payment_split_id: split.id },
          source: 'spree.core'
        )
        true
      end
    end
  end
end
