module Spree
  module PayoutProvider
    # The built-in provider: it keeps the books and moves no money.
    #
    # This is what a marketplace runs before it connects anything. Sellers
    # accrue earnings as their orders ship, those earnings batch into
    # settlements on schedule, and the operator sees exactly what is owed to
    # whom — then pays it by bank transfer and marks the settlement complete.
    #
    # An earning is confirmed immediately, because with no remote party there
    # is nothing to confirm: the seller has shipped and the marketplace holds
    # their money. A settlement, by contrast, stays pending until somebody says
    # it was actually sent — that is a claim about the outside world, and only
    # a person can make it here.
    class System < Base
      def transfer!(seller_transfer)
        seller_transfer.update!(status: 'completed')
        seller_transfer
      end

      # Deliberately does nothing. The payout waits in the operator's queue
      # until it is marked paid — recording it as settled here would assert a
      # bank transfer nobody has made.
      def pay!(seller_payout)
        seller_payout
      end

      # The ledger row is the whole reversal. Nothing was ever sent, so
      # nothing has to come back.
      #
      # Written only while the row still waits and still names this provider.
      # An earning nobody had sent can be given to a provider that does move
      # money, and its reversals go with it: from then on they are that
      # provider's to finish. And a row somebody recorded an outcome on since
      # the caller read it keeps that outcome.
      def reverse!(seller_transfer)
        Spree::SellerTransfer.retryable.where(id: seller_transfer.id, provider: self.class.provider_key).
          update_all(status: 'completed', updated_at: Time.current)
        seller_transfer.reload
      end
    end
  end
end
