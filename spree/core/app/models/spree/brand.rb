module Spree
  # The manufacturer or label of a product: "Nike", "Bosch". A product has at
  # most one (docs/plans/6.1-brands.md).
  class Brand < Spree.base_class
    include Spree::SingleStoreResource
    include Spree::HasCustomFields
    include Spree::Metadata

    has_prefix_id :brand

    publishes_lifecycle_events

    # `use: :history` keeps an old slug resolving after a rename, as a
    # collection's old permalink does.
    extend FriendlyId

    friendly_id :slug, use: :history

    has_many :products, class_name: 'Spree::Product', dependent: nil, inverse_of: :brand
    # Deleting a brand clears it from deleted products too, so one restored
    # later does not point at a brand that is gone.
    has_many :products_with_deleted, -> { with_deleted }, class_name: 'Spree::Product', dependent: :nullify, inverse_of: false

    validates :name, presence: true
    validates :slug, presence: true, uniqueness: { scope: :store_id, case_sensitive: false }

    before_validation :set_slug, if: :name

    scope :alphabetical, -> { order(:name, :id) }

    self.whitelisted_ransackable_attributes = %w[slug]
    search_by :name

    private

    # A slug sent with the brand is kept, otherwise it comes from the name;
    # renaming the brand later leaves the slug alone.
    def set_slug
      self.slug = (slug.presence || name).to_url
    end
  end
end
