require 'spec_helper'

RSpec.describe SpreeStripeTax::CalculationPresenter do
  use_record_fixtures

  let(:address) do
    Spree::Address.create!(
      first_name: 'John',
      last_name: 'Doe',
      address1: '1 Pike St',
      company: 'Company',
      phone: '555-555-0199',
      city: 'Seattle',
      state_code: 'WA',
      country_code: 'US',
      zipcode: '98109'
    )
  end
  let(:cart) { spree_carts(:empty).tap { |cart| cart.update!(ship_address: address, bill_address: address) } }
  let(:line_item) { Spree::LineItem.create!(variant: spree_variants(:shirt), quantity: 2, cart: cart, order: nil, price: 100) }
  let(:origin) do
    create_stock_location(
      name: 'Main warehouse', store: @default_store, address1: '1600 Pennsylvania Ave NW',
      city: 'Washington', zipcode: '20500', state_code: 'WA'
    )
  end
  let(:portions) { [SpreeStripeTax::OriginGroups::Portion.new(item: line_item, quantity: 2, minor: 20_000)] }
  let(:exempt) { false }
  let(:group) { SpreeStripeTax::OriginGroups::Group.new(origin: origin, exempt: exempt, items: portions) }

  def body(tax_identifier: nil, tax_inclusive: false, tax_date: nil)
    described_class.new(owner: cart, group: group, tax_identifier: tax_identifier, tax_inclusive: tax_inclusive, tax_date: tax_date).call
  end

  it 'sends each portion with its own quantity and amount, the customer and the origin' do
    result = body

    expect(result[:currency]).to eq('usd')
    expect(result[:line_items].sole).to eq(amount: 20_000, quantity: 2, reference: line_item.prefixed_id, tax_behavior: 'exclusive')
    expect(result[:customer_details]).to include(
      address: include(line1: '1 Pike St', postal_code: '98109', state: 'WA'),
      address_source: described_class.address_source(cart)
    )
    expect(result[:ship_from_details][:address]).to include(postal_code: '20500')
    expect(result).not_to have_key(:shipping_cost)
  end

  it 'sends an alpha-3 origin country as alpha-2' do
    origin.update!(country_code: 'USA')

    expect(body.dig(:ship_from_details, :address, :country)).to eq('US')
  end

  it 'sends the tax code of the line and of the shipping' do
    # A save copies the variant's category onto the line, so the code has to live there.
    line_item.variant.update!(tax_category: Spree::TaxCategory.create!(name: 'Clothing', store: @default_store, tax_code: 'txcd_30011000'))
    line_item.save!
    fulfillment = Spree::Fulfillment.create!(cart: cart, stock_location: origin, cost: 5).tap do |fulfillment|
      fulfillment.add_delivery_method(spree_delivery_methods(:ups), true)
    end
    fulfillment.delivery_method.update!(tax_category: Spree::TaxCategory.create!(name: 'Freight', store: @default_store, tax_code: 'txcd_92010001'))
    portions << SpreeStripeTax::OriginGroups::Portion.new(item: fulfillment, quantity: 1, minor: 500)

    result = body

    expect(result[:line_items].sole[:tax_code]).to eq('txcd_30011000')
    expect(result[:shipping_cost]).to eq(amount: 500, tax_behavior: 'exclusive', tax_code: 'txcd_92010001')
  end

  it 'marks an inclusive market' do
    expect(body(tax_inclusive: true)[:line_items].sole[:tax_behavior]).to eq('inclusive')
  end

  context 'with an exempt group' do
    let(:exempt) { true }

    it 'sends customer_exempt' do
      expect(body[:customer_details][:taxability_override]).to eq('customer_exempt')
    end
  end

  it 'sends a tax id Stripe supports with its type and value' do
    identifier = Spree::TaxIdentifier.new(kind: 'eu_vat', value: 'DE123456789')

    expect(body(tax_identifier: identifier)[:customer_details][:tax_ids]).to eq([{ type: 'eu_vat', value: 'DE123456789' }])
  end

  it 'leaves out a tax id Stripe does not know' do
    identifier = Spree::TaxIdentifier.new(kind: 'unknown', value: 'X1')

    expect(body(tax_identifier: identifier)[:customer_details]).not_to have_key(:tax_ids)
  end

  it 'sends the tax date as a Unix time' do
    date = 40.days.ago

    expect(body(tax_date: date)[:tax_date]).to eq(date.to_time.to_i)
  end
end
