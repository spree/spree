store = Spree::Current.store

# Find products created by the product import
product_1 = store.products.find_by(name: 'Automatic Espresso Machine')
product_2 = store.products.find_by(name: 'Drip Coffee Maker 1.5L')

unless product_1 && product_2
  puts '  Skipping orders: required products not found'
  return
end

# Orders must be in a currency the store sells, and the products need a price in it.
currency = store.default_currency

unless [product_1, product_2].all? { |product| product.default_variant.amount_in(currency) }
  puts "  Skipping orders: the sample products have no price in #{currency}"
  return
end

# Build addresses for orders
us_iso = 'US'
ny_abbr = 'NY'

billing_address = Spree::Address.find_or_create_by!(
  first_name: 'John',
  last_name: 'Doe',
  address1: '7735 Old Georgetown Rd',
  city: 'Bethesda',
  state_abbr: ny_abbr,
  postal_code: '20814',
  country_code: us_iso,
  phone: '555-0199'
)

shipping_address = Spree::Address.find_or_create_by!(
  first_name: 'John',
  last_name: 'Doe',
  address1: '1600 Pennsylvania Ave NW',
  city: 'Washington',
  state_abbr: ny_abbr,
  postal_code: '20500',
  country_code: us_iso,
  phone: '555-0199'
)

# Create orders. Numbers are fixed rather than generated — the number is the
# `first_or_create!` key that makes a re-run idempotent — and match the 6.0
# sequential default so a sample store looks like a real one. Real orders
# created afterwards skip past taken values on their own. A sample order is
# found by its number and email, never by currency. Order numbers are unique
# across stores, so when another order (a real one, or another store's sample)
# took a number, this store's sample gets the next free one suffixed with the store id.
sample_email = 'spree@example.com'
sample_number = lambda do |number|
  candidates = [number, "#{number}-#{store.id}"] + (2..20).map { |attempt| "#{number}-#{store.id}-#{attempt}" }
  store.orders.where(number: candidates, email: sample_email).pick(:number) ||
    candidates.find { |candidate| !Spree::Order.unscoped.exists?(number: candidate) } ||
    raise("No free number left for the sample order #{number}")
end

numbers = %w[R1001 R1002].map { |number| sample_number.call(number) }

# The orders are created and set up in one transaction, so finding both means a
# run already finished them. What follows is not safe to repeat.
if store.orders.where(number: numbers, email: sample_email).count == numbers.size
  puts '  Skipping orders: the sample orders are already in place'
  return
end

ApplicationRecord.transaction do
  orders = []

  orders << store.orders.where(number: numbers[0], email: sample_email).first_or_create! do |order|
    order.currency = currency
    order.item_total = product_1.default_variant.amount_in(order.currency)
    order.adjustment_total = product_1.default_variant.amount_in(order.currency)
    order.total = product_1.default_variant.amount_in(order.currency) * 2
  end

  orders << store.orders.where(number: numbers[1], email: sample_email).first_or_create! do |order|
    order.currency = currency
    order.item_total = product_2.default_variant.amount_in(order.currency)
    order.adjustment_total = product_2.default_variant.amount_in(order.currency)
    order.total = product_2.default_variant.amount_in(order.currency) * 2
    order.shipping_address = shipping_address
    order.billing_address = billing_address
  end

  unless orders[0].line_items.any?
    orders[0].line_items.new(
      variant: product_1.default_variant,
      quantity: 1,
      price: product_1.default_variant.amount_in(orders[0].currency)
    ).save!
  end

  unless orders[1].line_items.any?
    orders[1].line_items.new(
      variant: product_2.default_variant,
      quantity: 1,
      price: product_2.default_variant.amount_in(orders[1].currency)
    ).save!
  end

  orders.each(&:rebuild_fulfillments!)

  Spree::Order.where(id: orders.map(&:id)).update_all(status: 'placed', completed_at: Time.current - 1.day)

  # Tax lines (zero-amount sample rows against the California rate)
  tax_rate = store.tax_rates.find_by(name: 'California')

  if tax_rate
    orders.each do |order|
      line_item = order.line_items.first
      next if line_item.nil?

      order.tax_lines.where(
        line_item: line_item,
        tax_rate: tax_rate,
        label: 'Tax'
      ).first_or_create! do |tax_line|
        tax_line.amount = 0
        tax_line.rate = tax_rate.amount
        tax_line.included = order.tax_inclusive?
        tax_line.provider_id = 'internal'
      end
    end
  end

  # Payments
  method = store.payment_methods.where(name: 'Credit Card', active: true).first

  if method
    Spree::Gateway.class_eval do
      def self.current
        Spree::Gateway::Bogus.new
      end
    end

    credit_card = Spree::CreditCard.find_or_initialize_by(gateway_customer_profile_id: 'BGS-1234', payment_method: method)
    credit_card.cc_type = 'visa'
    credit_card.month = 12
    credit_card.year = 2.years.from_now.year
    credit_card.last_digits = '1111'
    credit_card.name = 'Sean Schofield'
    credit_card.save!

    orders.each do |order|
      order.recalculate_totals!
      payment = order.payments.where(
        amount: BigDecimal(order.total, 4),
        source: credit_card.clone,
        payment_method: method
      ).first_or_create!
      payment.update_columns(status: 'pending', response_code: "BGS-#{SecureRandom.hex(6)}")
    end
  end

  # Statuses are derive-then-persist; the direct writes above bypass the
  # event subscribers, so recompute explicitly.
  orders.each { |order| order.reload.update_statuses! }

  # A return in progress, so the admin has something to look at. Built through
  # the workflows rather than by direct writes — they own every transition.
  # One of the sample orders, never a real one.
  first_complete_order = store.orders.complete.where(id: orders.map(&:id)).order(:id).first
  if first_complete_order && first_complete_order.fulfillment_items.any?
    # Its own savepoint: a return the store's policy refuses leaves no shipped
    # parcel behind, and the rest of the sample data stays.
    ApplicationRecord.transaction(requires_new: true) do
      fulfillment_item = first_complete_order.fulfillment_items.first

      # A customer can only return what has shipped, and the sample orders are
      # never fulfilled (their payments stay pending, which Fulfillments::Fulfill
      # refuses). Mark this one parcel as gone out — the same direct-write
      # shortcut the statuses above take — so the return below is accepted.
      fulfillment = fulfillment_item.fulfillment
      fulfillment.fulfillment_items.update_all(status: 'shipped')
      fulfillment.update_columns(status: 'fulfilled', fulfilled_at: Time.current)
      first_complete_order.reload.update_statuses!
      fulfillment_item.reload

      result = Spree::Returns::Create.call(
        order: first_complete_order,
        items: [{ fulfillment_item: fulfillment_item, quantity: 1 }],
        stock_location: fulfillment_item.fulfillment&.stock_location || store.stock_locations.first,
        reason: store.return_reasons.first,
        memo: 'Sample return'
      )

      unless result.success?
        puts "  Skipping the sample return: #{result.error}"
        raise ActiveRecord::Rollback
      end
    end
  end
end
