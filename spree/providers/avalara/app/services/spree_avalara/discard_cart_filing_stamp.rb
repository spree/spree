module SpreeAvalara
  # Takes the keys a filed sale is stamped with off an order made from a cart.
  # An order starts with its cart's metadata, which a storefront writes, and
  # the stamp decides which Avalara company the sale, its void and its credits
  # are reported under. Left there, a shopper could name that company, or one
  # the account does not hold so the sale is never filed.
  #
  # A cart copier, so it covers both ways a cart becomes an order: checkout,
  # and the draft order built from a cart.
  class DiscardCartFilingStamp
    # @param order [Spree::Order] the order the cart was copied onto
    # @return [void]
    def self.call(order:, **)
      metadata = order.metadata.to_h.stringify_keys
      return if metadata.slice(*SpreeAvalara::FILING_STAMP_KEYS).empty?

      order.metadata = metadata.except(*SpreeAvalara::FILING_STAMP_KEYS)
      order.update_column(:metadata, order.metadata)
    end
  end
end
