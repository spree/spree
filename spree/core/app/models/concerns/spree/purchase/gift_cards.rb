module Spree
  module Purchase
    # Gift-card application surface shared by Spree::Cart and Spree::Order.
    # One gift card can be used on many carts/orders, until it runs out.
    module GiftCards
      extend ActiveSupport::Concern

      included do
        belongs_to :gift_card, class_name: 'Spree::GiftCard', optional: true

        money_methods :gift_card_total
      end

      # The amount of the gift card applied to this record.
      #
      # @return [BigDecimal]
      def gift_card_total
        return 0.to_d unless gift_card.present?

        store_credit_ids = payments.store_credits.valid.pluck(:source_id)
        Spree::StoreCredit.where(id: store_credit_ids, originator: gift_card).sum(:amount)
      end

      # Whether a gift card or store credit may pay for this purchase. Not
      # when a line buys a gift card, which would turn one balance into
      # another (Spree::Product#payable_with_balance?).
      #
      # @return [Boolean]
      def payable_with_balance?
        line_items_with_variants(variant: :product).all? { |line_item| line_item.product.payable_with_balance? }
      end

      def total_minus_gift_cards
        total - gift_card_total
      end

      # @param gift_card [Spree::GiftCard]
      def apply_gift_card(gift_card)
        Spree.gift_card_apply_workflow.call(gift_card: gift_card, order: self)
      end

      def remove_gift_card
        Spree.gift_card_remove_workflow.call(order: self)
      end

      # @return [Spree::ServiceModule::Result, nil] the caller decides what a
      #   refusal means; Orders::Complete reports it rather than failing the
      #   order, since the card was already drawn down when it was applied.
      def redeem_gift_card
        return unless gift_card.present?

        Spree.gift_card_redeem_workflow.call(gift_card: gift_card)
      end

      # In-lock read-compute-write keeping the gift-card payment amount in
      # sync with the current total. Updates the payment in place instead
      # of remove + re-apply to avoid creating invalid payment records.
      def recalculate_gift_card
        return unless gift_card.present?

        payment = payments.checkout.store_credits.where(source: gift_card.store_credits).first
        return unless payment
        # Nothing is left for the card to pay, and a store credit cannot hold
        # a zero amount, so the card is released rather than resized.
        return remove_gift_card unless total.positive?

        gift_card.with_lock do
          # A locking read: a plain reload can return the transaction's older
          # snapshot, and a resize committed since would be applied again.
          payment.lock!
          new_amount = [gift_card.spendable_amount + payment.amount, total].min
          next if payment.amount == new_amount

          difference = new_amount - payment.amount
          payment.source.update_column(:amount, new_amount)
          # Skips Payment#max_amount, which can fail on stale in-memory state;
          # min() above bounds the amount.
          payment.update_store_credit_amount!(new_amount)
          gift_card.amount_used += difference
          gift_card.save!
        end
      end
    end
  end
end
