module Spree
  # Refuses a tax category that belongs to another store than the record's.
  module StoreOwnedTaxCategory
    extend ActiveSupport::Concern

    private

    def tax_category_must_belong_to_store
      # The column's own category: readers that fall back to a default would
      # hide a foreign id.
      tax_category = association(:tax_category).reader
      return if tax_category.nil? || store.nil?
      return if tax_category.store_id == store.id

      errors.add(:tax_category, :invalid)
    end
  end
end
