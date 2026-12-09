# A gift card product, so the demo store can sell one. The product import has
# no gift card column, so it is built here: one variant per amount, priced at
# its face value in the store's currency. The gift card flag moves the
# product to digital delivery and turns off stock tracking.
store = Spree::Current.store
currency = store.default_currency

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

  [25, 50, 100].each_with_index do |face_value, index|
    value = amount.option_values.find_or_create_by!(name: face_value.to_s) do |option_value|
      option_value.label = Spree::Money.new(face_value, currency: currency, no_cents_if_whole: true).to_s
      option_value.position = index + 1
    end

    variant = product.variants.create!(sku: "GIFT-CARD-#{face_value}", option_values: [value])
    variant.set_price(currency, face_value)
  end
end
