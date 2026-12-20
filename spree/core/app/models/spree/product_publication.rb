module Spree
  # Per-channel publication record. A Product is "published" on a Channel when
  # a ProductPublication exists for that pair; the optional window
  # (+published_at+/+unpublished_at+) gates customer visibility.
  #
  # The owning Store is derived via +channel.store+ — no +store_id+ column
  # lives on this table. Historic core had a +spree_products_stores+ join that
  # also carried the Product↔Store relation; in 5.5+ that responsibility moves
  # onto +Spree::Product#store_id+ directly, leaving this table single-purpose.
  class ProductPublication < Spree.base_class
    has_prefix_id :pp

    include Spree::ChannelPublication

    publication_of :product, inverse_of: :product_publications

    # After commit, so a publication saved with the product in the same set
    # is already there and is left as it is. The dates and whether to send
    # events are read when the row is written: later changes are not copied.
    # They are kept by row, as Rails may run the commit callback on another
    # instance of it saved later in the transaction.
    after_create if: -> { channel.default? } do
      self.class.in_this_transaction(:snapshots)[id] = [[product_id, published_at, unpublished_at], Spree::Events.enabled?]
    end
    after_create_commit do
      row, publish_events = self.class.find_in_transactions(:snapshots) { |snapshots| snapshots[id] }
      # A row deleted before the commit, as a bulk delete does, published nothing.
      next if row.nil? || !self.class.exists?(id)

      created = channel.publish_on_following_channels([row], publish_events: publish_events)
      product.association(:product_publications).reset if created.positive? && association(:product).loaded?
    end
    after_destroy { self.class.in_this_transaction(:removals)[[product_id.to_s, channel_id]] = true }

    # Whether an open transaction, or one whose commit callbacks are running,
    # took the product off the channel. Following the default channel then
    # leaves that channel alone.
    # @return [Boolean]
    def self.taken_off_in_transaction?(product_id, channel_id)
      find_in_transactions(:removals) { |removals| removals[[product_id.to_s, channel_id]] } || false
    end

    # Entries are kept under the transaction or savepoint that wrote them,
    # until that one is rolled back or its outermost transaction has run its
    # commit callbacks, and at most until the request or job ends.
    def self.in_this_transaction(key)
      state = (Spree::Current.publication_follow_state ||= {})
      by_transaction = (state[key] ||= {})
      transaction = connection.current_transaction
      by_transaction[transaction] ||= {}.tap do
        transaction.after_commit { by_transaction.delete(transaction) }
        transaction.after_rollback { by_transaction.delete(transaction) }
      end
    end

    def self.find_in_transactions(key, &)
      by_transaction = Spree::Current.publication_follow_state&.dig(key) || {}
      by_transaction.each_value.lazy.filter_map(&).first
    end

    self.whitelisted_ransackable_attributes = %w[product_id channel_id published_at unpublished_at]
    self.whitelisted_ransackable_associations = %w[product channel]
  end
end
