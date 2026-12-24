require 'spec_helper'

RSpec.describe Spree::Exports::PurchaseOrders, type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:user) { spree_admin_users(:admin) }
  let(:supplier) do
    Spree::Supplier.create!(
      contact_name: 'Dana Okafor',
      email: 'supplier1@example.com',
      phone: '555-0100',
      store: store,
      name: 'Acme Wholesale'
    )
  end
  let(:destination) do
    Spree::StockLocation.create!(
      country_code: 'US',
      state_code: 'NY',
      active: true,
      backorderable_default: true,
      propagate_all_variants: false,
      store: store,
      name: 'Brooklyn'
    )
  end
  let(:product) { spree_products(:shirt).tap { |product| product.update!(name: 'Denim Shirt') } }
  let(:variant) { Spree::Variant.create!(prices: [{ currency: 'USD', amount: 19.99 }], product: product, sku: 'DENIM-M') }

  let!(:purchase_order) do
    Spree::PurchaseOrder.create!(store: store, supplier: supplier, destination_location: destination).tap do |order|
      order.items.create!(variant: variant, quantity_ordered: 24, quantity_received: 20, quantity_rejected: 2, unit_cost: 12.5)
      order.update!(reference: 'ACME-0042', expected_at: Date.new(2026, 10, 1), cancel_by: Date.new(2026, 10, 15))
    end
  end

  def build_export(search_params: nil, record_selection: 'all')
    described_class.new(store: store, user: user, search_params: search_params, record_selection: record_selection)
  end

  describe '#generate_csv' do
    it 'writes one row per line with the order alongside, importable as it stands' do
      export = build_export
      export.save!
      export.generate

      rows = CSV.parse(export.attachment.download, headers: true)
      expect(rows.headers).to eq(Spree::CSV::PurchaseOrderItemPresenter::HEADERS)
      expect(rows.headers).to include(*Spree::ImportSchemas::PurchaseOrders.new.headers)

      row = rows.sole.to_h
      expect(row).to include(
        'reference' => 'ACME-0042', 'supplier' => 'Acme Wholesale', 'destination' => 'Brooklyn',
        'sku' => 'DENIM-M', 'quantity' => '24', 'unit_cost' => '12.50', 'currency' => store.default_currency,
        'expected_at' => '2026-10-01', 'cancel_by' => '2026-10-15',
        'number' => purchase_order.number, 'status' => 'draft', 'product_name' => 'Denim Shirt',
        'received' => '20', 'rejected' => '2'
      )
    end

    it 'writes every line of an order as its own row, under the same number' do
      other_variant = Spree::Variant.create!(prices: [{ currency: 'USD', amount: 19.99 }], product: product, sku: 'DENIM-L')
      purchase_order.items.create!(variant: other_variant, quantity_ordered: 6, unit_cost: 13)

      export = build_export
      export.save!
      export.generate

      rows = CSV.parse(export.attachment.download, headers: true)
      expect(rows.map { |row| row.values_at('number', 'sku', 'quantity') }).to contain_exactly(
        [purchase_order.number, 'DENIM-M', '24'],
        [purchase_order.number, 'DENIM-L', '6']
      )
    end

    it 'narrows to the orders a filter names' do
      other = Spree::PurchaseOrder.create!(store: store, supplier: supplier, destination_location: destination)
      other.items.create!(variant: variant, quantity_ordered: 10, unit_cost: 12.5)

      export = build_export(search_params: { number_eq: other.number }, record_selection: 'filtered')
      export.save!
      export.generate

      rows = CSV.parse(export.attachment.download, headers: true)
      expect(rows.map { |row| row['number'] }).to eq([other.number])
    end
  end

  it 'is gated by the purchasing scope, like the purchase order endpoints' do
    expect(described_class.required_scope).to eq(:purchasing)
    expect(described_class.model_class).to eq(Spree::PurchaseOrder)
  end
end
