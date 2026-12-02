# Legal details for the store's default business entity, then an invoice and
# a receipt generated for the first two sample orders, so the order page's
# Documents card and the invoice list have something to show.
store = Spree::Current.store

entity = store.default_business_entity
if entity.address.nil?
  entity.update!(
    name: "#{store.name} Inc.",
    registration_number: 'C4512345',
    address: { address1: '548 Market Street', city: 'San Francisco', state_abbr: 'CA', postal_code: '94104', country_code: 'US' },
    tax_identifiers_attributes: [{ kind: 'us_ein', value: '12-3456789' }]
  )
end

orders = store.orders.complete.where.missing(:invoices).order(:completed_at).limit(2)
orders.zip(%w[invoice receipt]).each do |order, kind|
  result = Spree::Invoices::Generate.call(order: order, kind: kind)
  puts "  Skipping #{kind} on #{order.number}: #{result.error}" unless result.success?
end
