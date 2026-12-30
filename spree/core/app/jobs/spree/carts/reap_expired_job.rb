module Spree
  module Carts
    # Tiered cart-expiry reaper: guest carts after
    # +guest_cart_expiry_days+, customer carts after
    # +customer_cart_expiry_days+, empty carts after
    # +empty_cart_expiry_hours+ — measured on updated_at, batched. Carts
    # with money attached (authorized/pending payment sessions or payment
    # transactions) are never reaped.
    class ReapExpiredJob < Spree::BaseJob
      queue_as Spree.queues.default

      def perform
        reap(empty_scope.where(updated_at: ...Spree::Config[:empty_cart_expiry_hours].hours.ago))
        reap(guest_scope.where(updated_at: ...Spree::Config[:guest_cart_expiry_days].days.ago))
        reap(customer_scope.where(updated_at: ...Spree::Config[:customer_cart_expiry_days].days.ago))
      end

      private

      def base_scope
        Spree::Cart.incomplete.
          where.not(id: Spree::PaymentSession.where(status: %w[pending processing]).select(:cart_id)).
          where.not(id: Spree::Payment.valid.where.not(cart_id: nil).select(:cart_id))
      end

      def empty_scope
        base_scope.where.missing(:line_items)
      end

      def guest_scope
        base_scope.where(customer_id: nil)
      end

      def customer_scope
        base_scope.where.not(customer_id: nil)
      end

      def reap(scope)
        each_store_of(scope) do |carts|
          carts.in_batches(of: 200) { |batch| batch.where.not(id: awaiting_refund_by_hand(batch)).destroy_all }
        end
      end

      # Its payment is the only record of money staff still have to refund at
      # the provider. Read in Ruby: the flag is in JSON metadata.
      def awaiting_refund_by_hand(batch)
        Spree::Payment.where(cart_id: batch.select(:id), status: Spree::Payment::INVALID_STATUSES).
          includes(:refunds).select(&:awaiting_refund_by_hand?).map(&:cart_id)
      end
    end
  end
end
