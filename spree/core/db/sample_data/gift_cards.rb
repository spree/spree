# A gift card product, so the demo store can sell one. The product import has
# no gift card column, so it is built here: one variant per amount, priced at
# its face value. The gift card flag moves the product to digital delivery
# and turns off stock tracking.
store = Spree::Current.store

amount = Spree::OptionType.for_store(store).find_or_initialize_by(name: 'gift-card-amount')
amount.label = 'Amount'
amount.kind = 'buttons'
amount.save!

product = Spree::Product.find_or_initialize_by(store: store, slug: 'gift-card')

if product.new_record?
  product.assign_attributes(
    name: 'Gift Card',
    description: 'Give the choice to someone else. The code arrives by email, on the day you pick, and works on anything in the store.',
    status: 'active',
    gift_card: true,
    product_type: Spree::ProductType.find_by(store: store, name: I18n.t('spree.seed.product_types.digital')),
    option_types: [amount]
  )
  product.save!
end

# The slug may belong to a product the store made itself: leave it alone.
unless product.gift_card?
  puts "  Skipping the gift card: the store's own 'gift-card' product is not a gift card"
  return
end

# Runs on every load, so a store that changed its currency since gets the
# gift card priced in the new one.
currency = store.default_currency

[25, 50, 100].each_with_index do |face_value, index|
  # A plain number: the gift card can be priced in several currencies, so a
  # currency symbol in the label would be wrong for all but one of them.
  value = amount.option_values.find_or_create_by!(name: face_value.to_s) do |option_value|
    option_value.label = face_value.to_s
    option_value.position = index + 1
  end

  variant = product.variants.find_or_create_by!(sku: "GIFT-CARD-#{face_value}") { |new_variant| new_variant.option_values = [value] }
  variant.set_price(currency, face_value) unless variant.amount_in(currency)
end
