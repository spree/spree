require 'spec_helper'

RSpec.describe Spree::DeliveryRateProvider::Freight do
  use_record_fixtures

  let(:store) { @default_store }
  let(:carton) { Spree::PackageType.create!(kind: 'carton', name: 'Carton', length: 40, width: 30, height: 25, dimensions_unit: 'cm') }
  let(:variant) do
    Spree::Variant.create!(
      product: spree_products(:shirt),
      sku: 'SKU-1',
      prices: [{ currency: 'USD', amount: 19.99 }],
      units_per_carton: 12,
      cartons_per_pallet: 40,
      carton_package_type: carton
    )
  end
  let(:delivery_method) do
    Spree::DeliveryMethod.create!(
      calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
      store: store,
      name: 'Pallet freight',
      rate_provider: described_class.name
    )
  end
  let(:package) do
    order = spree_orders(:empty)
    Spree::LineItem.create!(price: 10, order: order, variant: variant, quantity: 24)
    Spree::Stock::Coordinator.new(order.reload).packages.first
  end

  subject(:provider) { described_class.new(delivery_method) }

  it 'quotes a rate with no price rather than a free one' do
    estimate = provider.estimate(package)

    expect(estimate.unpriced).to be(true)
    expect(estimate.cost).to be_zero
  end

  it 'names the rate after the method the merchant configured' do
    expect(provider.estimate(package).name).to eq('Pallet freight')
  end

  # What the merchant sends the forwarder in place of a price.
  it 'carries the freight summary the forwarder will quote against' do
    summary = provider.estimate(package).metadata['freight_summary']

    expect(summary['total_units']).to eq(24)
    expect(summary['total_cartons']).to eq(2)
    expect(summary['total_pallets']).to eq(1)
    expect(summary['complete']).to be(true)
  end
end
