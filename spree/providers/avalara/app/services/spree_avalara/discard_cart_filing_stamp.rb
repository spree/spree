module SpreeAvalara
  # Takes the keys a filed sale is stamped with off a cart before it becomes an
  # order. An order starts with its cart's metadata, which a storefront writes,
  # and the stamp decides which Avalara company the sale, its void and its
  # credits are reported under. Left on the cart, a shopper could name that
  # company, or one the account does not hold so the sale is never filed.
  #
  # Registered on `carts.complete.validate`, which runs before the order exists.
  class DiscardCartFilingStamp
    # @param workflow [Spree::Carts::Complete]
    # @return [void]
    def call(workflow)
      cart = workflow.cart
      # A draft order completed from the admin holds what staff wrote.
      return unless cart.is_a?(Spree::Cart)

      metadata = cart.metadata.to_h.stringify_keys
      return if metadata.slice(*SpreeAvalara::FILING_STAMP_KEYS).empty?

      cart.metadata = metadata.except(*SpreeAvalara::FILING_STAMP_KEYS)
      cart.update_column(:metadata, cart.metadata)
    end
  end
end
