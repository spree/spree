require 'spec_helper'

RSpec.describe SpreeStripeTax::OriginGroups do
  let(:address) { create(:address, city: 'Seattle', state_code: 'WA', country_code: 'US', zipcode: '98109') }
  let(:cart) { create(:cart, store: @default_store, ship_address: address, bill_address: address) }
  let!(:line_item) { create(:line_item, cart: cart, order: nil, price: 100, quantity: 3) }

  def warehouse(name, zipcode)
    create(:stock_location, name: name, zipcode: zipcode)
  end

  def ship(location, units)
    create(:fulfillment, cart: cart, stock_location: location, cost: 5, tracking: nil).tap do |fulfillment|
      fulfillment.fulfillment_items.update_all(quantity: units)
    end
  end

  # The provider drops a canceled shipment before grouping. Its units are added back onto a live one.
  def groups(items = cart.taxable_items.reject { |item| item.is_a?(Spree::Fulfillment) && item.canceled? }, exemptions: [])
    described_class.new(owner: cart, items: items, exemptions: exemptions).call
  end

  def line_portions
    groups.flat_map(&:items).select { |portion| portion.item == line_item }
  end

  it 'splits a line by the units each warehouse ships' do
    ship(warehouse('One', '10001'), 1)
    ship(warehouse('Two', '10002'), 2)

    expect(line_portions.map { |portion| [portion.quantity, portion.minor] }).to contain_exactly([1, 10_000], [2, 20_000])
  end

  it 'splits $100 across three warehouses so the shares add up to exactly $100' do
    line_item.update_column(:taxable_adjustment_total, -200)
    %w[10001 10002 10003].each_with_index { |zipcode, index| ship(warehouse("W#{index}", zipcode), 1) }

    shares = line_portions.map(&:minor)
    expect(shares.sum).to eq(10_000)
    expect(shares).to contain_exactly(3334, 3333, 3333)
  end

  it 'splits the discounted amount, not the price' do
    line_item.update_column(:taxable_adjustment_total, -60)
    ship(warehouse('One', '10001'), 1)
    ship(warehouse('Two', '10002'), 2)

    expect(line_portions.sum(&:minor)).to eq(Spree::Money::Rounding.to_minor_units(line_item.reload.taxable_basis, cart.currency))
    expect(line_portions.sum(&:minor)).to eq(24_000)
  end

  it 'adds units a canceled shipment carried to the live shipment, under its shipping tax code' do
    one = warehouse('One', '10001')
    ship(one, 1).delivery_method.update!(tax_category: create(:tax_category, store: @default_store, tax_code: 'txcd_92010001'))
    ship(warehouse('Two', '10002'), 2).update_column(:status, 'canceled')

    expect(groups.sole.origin).to eq(one)
    expect([line_portions.sole.quantity, line_portions.sole.minor]).to eq([3, 30_000])
  end

  it 'adds leftover units to the earliest live shipment, whatever order the units load in' do
    later = ship(warehouse('Later', '10002'), 1)
    later.update_column(:created_at, 1.hour.from_now)
    earlier = warehouse('Earlier', '10001')
    ship(earlier, 1)

    portion = groups.find { |group| group.origin == earlier }.items.find { |entry| entry.item == line_item }
    expect(portion.quantity).to eq(2)
  end

  it 'sends units a canceled shipment carried from the fallback origin, so the whole line is quoted' do
    one = warehouse('One', '10001')
    ship(one, 1)
    ship(warehouse('Two', '10002'), 2).update_column(:status, 'canceled')

    portion = line_portions.sole
    expect([portion.quantity, portion.minor]).to eq([3, 30_000])
    expect(groups.find { |group| group.items.include?(portion) }.origin).to eq(one)
  end

  it 'keeps shipments with different shipping tax codes in separate groups, each with its own units' do
    location = warehouse('One', '10001')
    first = ship(location, 1)
    ship(location, 2)
    first.delivery_method.update!(tax_category: create(:tax_category, store: @default_store, tax_code: 'txcd_92010001'))

    expect(groups.size).to eq(2)
    expect(line_portions.map(&:quantity)).to contain_exactly(1, 2)
  end

  it 'puts exempt items in a group of their own' do
    other = create(:line_item, cart: cart, order: nil, price: 40)
    exemption = Spree::TaxExemption.new(
      reason_code: 'resale', country_code: 'US', state_code: 'WA',
      item_overrides: [Spree::TaxExemption::ItemOverride.new(item_id: other.prefixed_id, exempt: false)]
    )

    result = groups(exemptions: [exemption])

    expect(result.to_h { |group| [group.exempt, group.records] }).to eq(true => [line_item], false => [other])
  end

  it 'converts a zero-decimal currency without scaling it' do
    cart.update_column(:currency, 'JPY')

    expect(line_portions.sole.minor).to eq(300)
  end

  it 'refuses a line whose shipments carry more units than its quantity' do
    ship(warehouse('One', '10001'), 2)
    ship(warehouse('Two', '10002'), 2)

    expect { groups }.to raise_error(Spree::Tax::CalculationRefused)
  end
end
