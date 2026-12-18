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
# gift card priced and labelled in the new one.
currency = store.default_currency

[25, 50, 100].each_with_index do |face_value, index|
  label = Spree::Money.new(face_value, currency: currency, no_cents: true).to_s
  value = amount.option_values.find_or_create_by!(name: face_value.to_s) do |option_value|
    option_value.label = label
    option_value.position = index + 1
  end
  # Relabelled only when the gift card is the one product using this amount.
  value.update!(label: label) if value.label != label && value.products.where.not(id: product.id).none?

  variant = product.variants.find_or_create_by!(sku: "GIFT-CARD-#{face_value}") { |new_variant| new_variant.option_values = [value] }
  variant.set_price(currency, face_value) unless variant.amount_in(currency)
end
