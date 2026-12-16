require 'spec_helper'

RSpec.describe Spree::Products::ImportedPlaceholder do
  let(:store) { @default_store }
  let!(:placeholder) { described_class.create!(store: store, name: 'Old scarf', sku: 'SCARF-1', price: 20, currency: 'USD') }
  let(:order) do
    create_imported_order(variant: placeholder, store: store)
  end

  it 'is an archived product marked in metadata' do
    expect(placeholder.product).to be_archived
    expect(described_class.placeholder?(placeholder.product)).to be(true)
    expect(described_class.find_by_sku(store, 'scarf-1')).to eq(placeholder)
  end

  it 'is taken over by a product created later with its SKU' do
    order
    result = Spree.product_create_workflow.call(
      store: store, attributes: { name: 'Wool scarf', sku: 'SCARF-1', status: 'active', prices: [{ amount: 25, currency: 'USD' }] }
    )

    expect(result).to be_success
    new_variant = result.value.default_variant
    expect(order.line_items.sole.reload.variant).to eq(new_variant)
    expect(Spree::Product.find_by(id: placeholder.product_id)).to be_nil
  end

  it 'is taken over by a variant saved with its SKU' do
    order
    product = create(:product, store: store)

    variant = create(:variant, product: product, sku: 'SCARF-1')

    expect(order.line_items.sole.reload.variant).to eq(variant)
  end

  it 'leaves a variant of a different SKU alone' do
    create(:variant, sku: 'OTHER-1')

    expect(placeholder.reload.sku).to eq('SCARF-1')
  end

  it 'is matched by name for a line with no SKU' do
    nameless = described_class.create!(store: store, name: 'Mystery box', sku: nil, price: 5, currency: 'USD')

    expect(described_class.find_by_name(store, 'Mystery box')).to eq(nameless)
  end
end
