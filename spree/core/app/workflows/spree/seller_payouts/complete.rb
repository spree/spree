module Spree
  module SellerPayouts
    # Records that a settlement actually reached the seller.
    #
    # Two callers, one meaning. An operator running the built-in provider marks
    # a payout paid once they have sent the bank transfer; a connected provider
    # marks it paid when its webhook says the money landed. Either way this is
    # a claim about the outside world, which is why nothing asserts it
    # automatically at the moment a payout is created.
    #
    # Completing is what debits the seller's balance, since the balance is
    # earnings less *completed* settlements.
    class Complete < Spree::Workflow
      hooks :validate, :after_complete

      # `unresolved` is claimable too: it is the settlement whose outcome was
      # never known, and this is the answer it was waiting for.
      CLAIMABLE_STATUSES = %w[pending processing unresolved].freeze

      # @param seller_payout [Spree::SellerPayout]
      # @param reference [String, nil] the provider's own id for the
      #   settlement, when one made it
      # @return [Spree::ServiceModule::Result]
      def perform(seller_payout:, reference: nil)
        super

        step :replay_completed
        run_hooks :validate
        step :mark_completed
        run_hooks :after_complete

        seller_payout.publish_event('seller_payout.completed')
        success(seller_payout)
      end

      private

      # A webhook can arrive twice, and an operator can double-click. The cheap
      # read catches the ordinary case; the write below catches the race.
      def replay_completed
        halt!(seller_payout) if seller_payout.reload.completed?
      end

      # Compare-and-swap on the terminal write, because an operator marking a
      # bank transfer sent can race the provider's own webhook saying the same
      # thing. Both would pass the read above, both would write `completed`,
      # and the completion event — public API a subscriber may act on — would
      # fire twice for one settlement.
      def mark_completed
        # Asked first so a payout that cannot be paid at all is not refused for
        # its reference instead, sending the operator to correct the wrong thing.
        refuse_unclaimable unless CLAIMABLE_STATUSES.include?(seller_payout.status)
        refuse_reference_taken_by_another_settlement

        attributes = { status: 'completed', updated_at: Time.current }
        attributes[:reference] = reference if reference.present?

        claimed = claim(attributes)

        refuse_unclaimable if claimed.zero?

        seller_payout.reload
      end

      # The check above cannot see a second caller filing the same reference
      # against another payout at the same moment, so the unique index has the
      # last word. Inside its own savepoint, so the violation does not poison a
      # transaction the caller holds open.
      def claim(attributes)
        Spree::SellerPayout.transaction(requires_new: true) do
          Spree::SellerPayout.where(id: seller_payout.id, status: CLAIMABLE_STATUSES).update_all(attributes)
        end
      rescue ActiveRecord::RecordNotUnique
        seller_payout.errors.add(:reference, :taken_by_another_payout, reference: reference)
        failure(seller_payout)
      end

      # Refused rather than halted: a halt answers success, and the caller
      # would report a payout paid that still reads as owed.
      def refuse_reference_taken_by_another_settlement
        return unless reference_taken_by_another_settlement?

        seller_payout.errors.add(:reference, :taken_by_another_payout, reference: reference)
        failure(seller_payout)
      end

      # Lost the race to another caller completing it, which is the replay
      # above arriving late; anything else (a failed settlement) cannot be paid.
      def refuse_unclaimable
        halt!(seller_payout) if seller_payout.reload.completed?

        seller_payout.errors.add(:base, :cannot_complete, status: seller_payout.status)
        failure(seller_payout)
      end

      # Whether this reference already names a different settlement, in which
      # case that movement is recorded and completing this row would record it
      # twice. Reachable through a settlement whose outcome was never
      # established: it holds no reference of its own, so it is matched by the
      # id we sent rather than the provider's, and a redelivered event can name
      # one already filed.
      #
      # Asked before the write so the ordinary case never reaches the unique
      # index; `claim` covers the race this read cannot see.
      def reference_taken_by_another_settlement?
        return false if reference.blank?

        Spree::SellerPayout.where(provider: seller_payout.provider, reference: reference).
          where.not(id: seller_payout.id).exists?
      end
    end
  end
end
