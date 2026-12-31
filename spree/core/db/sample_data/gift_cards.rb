# A gift card product, so the demo store can sell one. The product import has
# no gift card column, so it is built here: one variant per amount, priced at
# its face value in the store's currency. The gift card flag moves the product
# to digital delivery and turns off stock tracking. A store that already has a
# product under this slug keeps it as it is.
store = Spree::Current.store

product = Spree::Product.find_or_initialize_by(store: store, slug: 'gift-card')

unless product.new_record?
  puts '  Skipping the gift card: the store already has a gift-card product'
  return
end

amount = Spree::OptionType.for_store(store).find_or_initialize_by(name: 'gift-card-amount')
amount.label = 'Amount'
amount.kind = 'buttons'
amount.save!

product.assign_attributes(
  name: 'Gift Card',
  description: 'Give the choice to someone else. The code arrives by email, on the day you pick, and works on anything in the store.',
  status: 'active',
  gift_card: true,
  product_type: Spree::ProductType.find_by(store: store, name: I18n.t('spree.seed.product_types.digital')),
  option_types: [amount]
)
product.save!

currency = store.default_currency

[25, 50, 100].each_with_index do |face_value, index|
  # A plain number: the gift card can be priced in several currencies, so a
  # currency symbol in the label would be wrong for all but one of them.
  value = amount.option_values.find_or_create_by!(name: face_value.to_s) do |option_value|
    option_value.label = face_value.to_s
    option_value.position = index + 1
  end

  variant = product.variants.create!(sku: "GIFT-CARD-#{face_value}", option_values: [value])
  variant.set_price(currency, face_value)
end

# Saving the product created a variant without an amount or a price, which the
# storefront would open on and show as out of stock.
product.variants.where.missing(:option_value_variants).destroy_all
product.update_column(:default_variant_id, product.variants.reload.first.id)
