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

    # After commit, so a publication saved with the product in the same set
    # is already there and is left as it is. Whether to send events is read
    # when the row is written, as the row's own events are.
    before_create { @follow_with_events = Spree::Events.enabled? }
    after_create_commit do
      created = channel.publish_on_following_channels([[product_id, published_at, unpublished_at]], publish_events: @follow_with_events)
      product.association(:product_publications).reset if created.positive? && association(:product).loaded?
    end
    after_destroy { self.class.send(:note_taken_off, product_id, channel_id) }

    # Whether the open transaction took the product off the channel, which
    # following the default channel then leaves alone. Kept until the
    # transaction ends, after the publications' commit callbacks ran.
    # @return [Boolean]
    def self.taken_off_in_transaction?(product_id, channel_id)
      ActiveSupport::IsolatedExecutionState[REMOVALS_KEY]&.include?([product_id.to_s, channel_id]) || false
    end

    def self.note_taken_off(product_id, channel_id)
      state = ActiveSupport::IsolatedExecutionState
      unless state[REMOVALS_KEY]
        state[REMOVALS_KEY] = Set.new
        transaction = connection.current_transaction
        transaction.after_commit { state.delete(REMOVALS_KEY) }
        transaction.after_rollback { state.delete(REMOVALS_KEY) }
      end
      state[REMOVALS_KEY] << [product_id.to_s, channel_id]
    end
    private_class_method :note_taken_off

    self.whitelisted_ransackable_attributes = %w[product_id channel_id published_at unpublished_at]
    self.whitelisted_ransackable_associations = %w[product channel]
  end
end
