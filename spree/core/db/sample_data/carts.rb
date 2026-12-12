# Open carts for Orders → Carts: abandoned and active, from signed-in
# customers and from guests, some with an email and some without. Each is
# keyed on a fixed token so a re-run finds it instead of adding another. Token
# uniqueness spans every store, so each token carries the store's id.
store = Spree::Current.store

variants = store.products.where(name: ['Automatic Espresso Machine', 'Drip Coffee Maker 1.5L']).
           filter_map(&:default_variant)

if variants.empty?
  puts '  Skipping carts: required products not found'
  return
end

customer = ->(email) { Spree.customer_class.find_by(email: email) }

address = lambda do |first_name, last_name|
  Spree::Address.find_or_create_by!(
    first_name: first_name, last_name: last_name, address1: '350 Fifth Avenue', city: 'New York',
    state_abbr: 'NY', postal_code: '10118', country_code: 'US', phone: '555-0100'
  )
end

carts = [
  { token: 'sample-cart-01', customer: 'sarah.johnson@example.com', started: 3.days, changed: 3.days, items: [1] },
  { token: 'sample-cart-02', customer: 'michael.chen@example.com', email: 'michael.chen@example.com', name: %w[Michael Chen],
    started: 5.days, changed: 4.days, items: [1, 2] },
  { token: 'sample-cart-03', customer: 'emily.rodriguez@example.com', started: 26.hours, changed: 25.hours, items: [2] },
  { token: 'sample-cart-04', customer: 'james.patel@example.com', started: 2.hours, changed: 30.minutes, items: [1] },
  { token: 'sample-cart-05', email: 'guest.buyer@example.com', name: %w[Taylor Reed], started: 2.days, changed: 2.days, items: [1, 1] },
  { token: 'sample-cart-06', email: 'weekend.shopper@example.com', name: %w[Jordan Lane], started: 9.days, changed: 8.days, items: [3] },
  { token: 'sample-cart-07', email: 'just.browsing@example.com', started: 1.hour, changed: 10.minutes, items: [1] },
  { token: 'sample-cart-08', started: 4.days, changed: 4.days, items: [1] },
  { token: 'sample-cart-09', started: 30.hours, changed: 30.hours, items: [2, 1] },
  { token: 'sample-cart-10', started: 3.hours, changed: 3.hours, items: [1] },
  { token: 'sample-cart-11', customer: 'olivia.thompson@example.com', started: 12.days, changed: 11.days, items: [1, 1] },
  { token: 'sample-cart-12', customer: 'william.davis@example.com', email: 'william.davis@example.com', name: %w[William Davis],
    started: 6.hours, changed: 5.hours, items: [1] }
]

market = store.default_market

carts.each do |attributes|
  token = "#{attributes[:token]}-#{store.id}"
  next if store.carts.exists?(token: token)

  ApplicationRecord.transaction do
    cart = store.carts.create!(
      token: token,
      customer: attributes[:customer] && customer.call(attributes[:customer]),
      email: attributes[:email],
      bill_address: attributes[:name] && address.call(*attributes[:name]),
      market: market,
      channel: store.default_channel,
      currency: market.currency,
      locale: market.default_locale
    )

    # An item the store cannot price, such as a USD-only variant in a EUR
    # store, would leave an empty cart that a re-run then skips for good.
    added = attributes[:items].each_with_index.all? do |quantity, index|
      Spree.cart_add_item_workflow.call(cart: cart, variant: variants[index % variants.size], quantity: quantity).success?
    end

    unless added
      puts "  Skipping cart #{token}: its items cannot be added in #{market.currency}"
      raise ActiveRecord::Rollback
    end

    cart.update_columns(created_at: attributes[:started].ago, updated_at: attributes[:changed].ago)
  end
end
