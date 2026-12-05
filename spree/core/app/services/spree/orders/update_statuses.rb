module Spree
  module Orders
    # The ONLY writer of +payment_status+ and +fulfillment_status+.
    # Derive-then-persist: statuses are recomputed from payment/refund/
    # fulfillment records and stored in indexed columns so admin filtering
    # keeps working. Triggered from payment/refund/fulfillment/return event
    # subscribers, and by each edit service that moves an order's total
    # (fees, discounts, items) once it has re-summed — no event announces
    # that change. Never inline from controllers.
    class UpdateStatuses
      prepend Spree::ServiceModule::Base

      PAYMENT_STATUSES = Spree::Order::PAYMENT_STATUSES

      # Derived and written under the order's row lock, so a recomputation
      # that read older money cannot overwrite a newer one, and the change
      # into `refunded` is seen exactly once.
      def call(order:)
        entered_refunded = Spree::Order.transaction do
          previous = Spree::Order.lock.where(id: order.id).pick(:payment_status)
          payment_status = payment_status_for(order)
          order.update_columns(
            payment_status: payment_status,
            fulfillment_status: fulfillment_status_for(order),
            updated_at: Time.current
          )
          (payment_status == 'refunded' && previous != 'refunded').tap do |entered|
            revoke_digital_access(order) if entered
          end
        end
        order.publish_event('order.refunded') if entered_refunded
        success(order)
      end

      private

      # An order that has given all its money back grants no downloads. Inside
      # the status transaction, so a failure leaves the order unrefunded and
      # the next recomputation tries again; only on the change into
      # `refunded`, so a link a merchant restored afterwards stays restored.
      # A partial refund keeps access; a refunded return revokes its own units
      # in Spree::Returns::Refund.
      def revoke_digital_access(order)
        order.digital_links.revoke_all!
      end

      # Money is quantized to currency precision before comparing, and
      # granted refunds are subtracted from the target total — the two rules
      # every derivation implementation gets wrong first.
      def payment_status_for(order)
        currency = ::Money::Currency.find(order.currency) || ::Money::Currency.find('USD')
        precision = currency.exponent

        captured, authorized, refunded = money_for(order).map { |amount| quantize(amount, precision) }
        target = quantize(order.total, precision) - refunded
        net_captured = captured - refunded

        if order.canceled? && net_captured <= 0 && captured.positive?
          'voided'
        elsif refunded.positive? && net_captured <= 0
          'refunded'
        elsif refunded.positive?
          'partially_refunded'
        elsif captured.zero? && authorized.zero?
          'none'
        elsif captured.zero?
          'authorized'
        elsif net_captured > target
          'overcharged'
        elsif net_captured >= target
          'paid'
        else
          'partially_paid'
        end
      end

      # What has been authorised, captured and refunded against this order.
      #
      # An order placed in a split checkout owns no payments — the customer
      # made one payment against the group — so its figures come from its share
      # of them. That is precisely what a payment split records, and it is why
      # the shares are stored rather than recomputed: once one seller has
      # shipped and been captured while another has not, no proportion of the
      # group's totals can describe either.
      #
      # Refunded spans both ledgers. A refund paid as store credit writes no
      # {Spree::Refund} row, and counting only those rows left an order that
      # had given every penny back still reading `paid`.
      #
      # @return [Array(BigDecimal, BigDecimal, BigDecimal)] captured,
      #   authorized and refunded, in that order
      def money_for(order)
        credited = order.store_credit_refunds.sum(:amount)

        unless order.order_group_id.present?
          # A payment waiting on its provider's answer to a capture or void
          # still holds its authorization.
          return [
            order.payments.valid.completed.sum(:amount),
            order.payments.valid.with_status(:pending, :requested).sum(:amount),
            order.refunds.completed_or_unset.sum(:amount) + credited
          ]
        end

        splits = order.payment_splits.to_a
        captured = splits.sum(&:captured_amount)

        # Authorized means still to draw: what the shares allow, less what has
        # already been taken against them.
        [captured, splits.sum(&:authorized_amount) - captured, splits.sum(&:refunded_amount) + credited]
      end

      # Rolls the fulfillments up into one word for filtering and display.
      #
      # Canceled fulfillments are ignored unless they are all there is: an
      # order whose second parcel was recalled is still described by the first.
      # A mix that includes anything handed over reads as `partial`; otherwise
      # the shared status stands. `delivered` only when every parcel arrived.
      def fulfillment_status_for(order)
        return 'backorder' if order.backordered?

        statuses = order.fulfillments.reload.pluck(:status).uniq
        return if statuses.empty?

        live = statuses - ['canceled']
        # Every parcel recalled: on a canceled order that is the end of the
        # story, on a placed one the goods are still owed and a new fulfillment
        # is how they go out — so it reads as work remaining, not as canceled.
        return (order.canceled? ? 'canceled' : 'unfulfilled') if live.empty?
        return live.first if live.size == 1

        live.intersect?(%w[fulfilled delivered]) ? 'partial' : 'unfulfilled'
      end

      def quantize(amount, precision)
        Spree::Money::Rounding.quantize(amount, precision)
      end

      # Invoicing reads the same figures to tell what the buyer has paid.
      public :money_for
    end
  end
end
