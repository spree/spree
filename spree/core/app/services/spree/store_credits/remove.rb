module Spree
  module StoreCredits
    class Remove
      prepend Spree::ServiceModule::Base

      def call(order:)
        return failed unless order

        ApplicationRecord.transaction do
          store_credit_payments(order).checkout.map(&:invalidate!) unless order.completed?
        end

        store_credit_payments(order.reload).valid.any? ? failure(order) : success(order)
      end

      private

      # A gift card also pays through a store credit, but it is taken off the order
      # with Spree::GiftCards::Remove, which returns its balance to the card.
      def store_credit_payments(order)
        order.payments.store_credits.where.not(source_id: Spree::StoreCredit.with_gift_card.select(:id))
      end
    end
  end
end
