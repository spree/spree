module Spree
  # Per-channel publication of a category. A category is visible on a
  # channel's storefront only while it and every ancestor have an open
  # publication there (Spree::Category.published_on).
  class CategoryPublication < Spree.base_class
    has_prefix_id :ctgpub

    include Spree::ChannelPublication

    publication_of :category, inverse_of: :publications

    # The nearest ancestor of the category that is not live on this channel.
    # It hides the category there whatever this publication's window says.
    #
    # @return [String, nil] its prefixed id
    def hidden_by_ancestor_id
      ancestor_id = category.hiding_ancestor_id_on(channel_id)
      ancestor_id && Spree::Category.prefixed_id_for(ancestor_id)
    end

    self.whitelisted_ransackable_attributes = %w[category_id channel_id published_at unpublished_at]
  end
end
