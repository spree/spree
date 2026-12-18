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

    REMOVALS_KEY = :spree_product_publications_taken_off
    SNAPSHOTS_KEY = :spree_product_publications_follow_snapshots

    # After commit, so a publication saved with the product in the same set
    # is already there and is left as it is. The dates and whether to send
    # events are read when the row is written: later changes are not copied.
    # They are kept by row, as Rails may run the commit callback on another
    # instance of it saved later in the transaction.
    after_create do
      self.class.send(:in_this_transaction, SNAPSHOTS_KEY)[id] = [[product_id, published_at, unpublished_at], Spree::Events.enabled?]
    end
    after_create_commit do
      row, publish_events = self.class.send(:find_in_transactions, SNAPSHOTS_KEY) { |snapshots| snapshots[id] }
      # A row deleted before the commit, as a bulk delete does, published nothing.
      next if row.nil? || !self.class.exists?(id)

      created = channel.publish_on_following_channels([row], publish_events: publish_events)
      product.association(:product_publications).reset if created.positive? && association(:product).loaded?
    end
    after_destroy { self.class.send(:in_this_transaction, REMOVALS_KEY)[[product_id.to_s, channel_id]] = true }

    # Whether an open transaction, or one whose commit callbacks are running,
    # took the product off the channel. Following the default channel then
    # leaves that channel alone.
    # @return [Boolean]
    def self.taken_off_in_transaction?(product_id, channel_id)
      find_in_transactions(REMOVALS_KEY) { |removals| removals[[product_id.to_s, channel_id]] } || false
    end

    # Entries are kept under the transaction or savepoint that wrote them,
    # until that one is rolled back or its outermost transaction has run its
    # commit callbacks. Entries a failed commit callback left are dropped here.
    def self.in_this_transaction(key)
      by_transaction = (ActiveSupport::IsolatedExecutionState[key] ||= {})
      by_transaction.delete_if { |transaction, _| transaction.state.fully_committed? || transaction.state.rolledback? }
      transaction = connection.current_transaction
      by_transaction[transaction] ||= {}.tap do
        transaction.after_commit { by_transaction.delete(transaction) }
        transaction.after_rollback { by_transaction.delete(transaction) }
      end
    end

    def self.find_in_transactions(key, &)
      by_transaction = ActiveSupport::IsolatedExecutionState[key] || {}
      by_transaction.each_value.lazy.filter_map(&).first
    end
    private_class_method :in_this_transaction, :find_in_transactions

    self.whitelisted_ransackable_attributes = %w[product_id channel_id published_at unpublished_at]
    self.whitelisted_ransackable_associations = %w[product channel]
  end
end
