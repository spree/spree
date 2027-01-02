module Spree
  # Membership of one product in a catalog's assortment.
  class CatalogProduct < Spree.base_class
    has_prefix_id :catp

    publishes_lifecycle_events only: %i[create delete]

    belongs_to :catalog, class_name: 'Spree::Catalog', touch: true, inverse_of: :catalog_products
    belongs_to :product, class_name: 'Spree::Product'

    validates :product_id, uniqueness: { scope: [:catalog_id, *spree_base_uniqueness_scope] }
    validate :product_in_same_store

    delegate :store, :store_id, to: :catalog

    # A product's search document lists the catalogs it is in. Skipped when
    # the catalog or the product goes: neither leaves a document to correct.
    after_commit :reindex_product, on: %i[create destroy], unless: :destroyed_by_association

    private

    def reindex_product
      product&.enqueue_search_index if Spree.search_provider.constantize.indexing_required?
    end

    def product_in_same_store
      return if product.nil? || catalog.nil?
      return if product.store_id == catalog.store_id

      errors.add(:product, :invalid)
    end
  end
end
