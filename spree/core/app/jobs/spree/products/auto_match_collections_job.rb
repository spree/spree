module Spree
  module Products
    class AutoMatchCollectionsJob < ::Spree::BaseJob
      queue_as Spree.queues.collections

      # @param product_id [Integer]
      # @param changed [Array<String>, nil] what changed about the product; nil for everything
      def perform(product_id, changed = nil)
        product = Spree::Product.find_by(id: product_id)
        return unless product.present?

        Rails.cache.delete(Spree::Product.auto_match_collections_pending_key(product.store_id, product.id, changed))
        product.reload
        Spree::Products::AutoMatchCollections.call(product: product, changed: changed)
      end
    end
  end
end
