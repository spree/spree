# Links each product type to the category its products live in, so a merchant
# creating a new product of that type gets the category suggested for free.
#
# Runs after the product import because the import is what creates the
# categories — before it there is nothing to link to. Seeding is additive and
# only applies to products created from here on, so linking after the fact
# changes nothing about the imported catalog.
store = Spree::Current.store

# Each type is named after the department its products live in.
%w[Bedroom Bath Kitchen Decor Lighting Furniture Fragrance Kids].each do |name|
  product_type = store.product_types.find_by(name: name)
  next if product_type.nil?

  # Found by name, then permalink, in the store's language, as the import does.
  category = I18n.with_locale(store.default_locale) do
    departments = store.categories.where(parent: nil)
    departments.with_matching_name(name).first || departments.find_by(permalink: name.to_url)
  end
  next if category.nil? || product_type.categories.include?(category)

  product_type.categories << category
end
