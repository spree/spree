module Spree
  # A product a collection's rules may not match. Excluding removes the
  # membership the rules made; lifting the exclusion regenerates the
  # collection, which brings the product back if the rules still match. A
  # hand-picked product cannot be excluded (remove it from the collection
  # instead), and hand-picking an excluded product lifts the exclusion: of the
  # two a product has at most one.
  class CollectionExclusion < Spree.base_class
    has_prefix_id :cexcl

    belongs_to :collection, class_name: 'Spree::Collection', inverse_of: :exclusions, touch: true
    belongs_to :product, class_name: 'Spree::Product'

    validates :product_id, uniqueness: { scope: spree_base_uniqueness_scope + [:collection_id] }
    validate :product_belongs_to_collection_store, if: -> { collection && product }
    validate :product_not_hand_picked, on: :create, if: -> { collection && product }

    after_create :remove_rule_membership
    after_destroy_commit -> { collection.enqueue_regenerate_products }

    self.whitelisted_ransackable_attributes = %w[collection_id product_id]

    private

    def product_belongs_to_collection_store
      errors.add(:product, :invalid) unless product.store_id == collection.store_id
    end

    def product_not_hand_picked
      membership = Spree::ProductCollection.find_by(collection_id: collection_id, product_id: product_id)
      errors.add(:product, :hand_picked) if membership&.hand_picked?
    end

    def remove_rule_membership
      Spree::Collections::RemoveProducts.call(collections: [collection], products: [product], source: 'rule')
    end
  end
end
