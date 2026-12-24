require 'spec_helper'

describe Spree::FulfillmentProvider::Digital, type: :model do
  use_record_fixtures

  subject(:provider) { described_class.new }

  it 'auto-fulfills on order completion' do
    expect(provider.auto_fulfill?).to be(true)
  end

  describe '#create_fulfillment' do
    let(:digital_product) do
      Spree::Product.create!(
        name: 'Ebook 1',
        sku: 'EBOOK-1',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        track_inventory: false,
        delivery_profile: Spree::DeliveryProfiles::Digital.find_or_create_by!(store: @default_store, name: 'Digital')
      )
    end
    let(:variant) do
      Spree::Variant.create!(
        sku: 'SKU-1',
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: digital_product,
        digitals: digitals
      )
    end
    let(:digitals) do
      %i[shirt cap].map do |name|
        Spree::DigitalAsset.create!(
          attachment: attachable_fixture('thinking-cat.jpg'),
          variant: spree_variants(name)
        )
      end
    end
    let(:order) { spree_orders(:empty) }
    let!(:line_item) { Spree::LineItem.create!(price: 10, order: order, variant: variant, quantity: 3) }
    let!(:fulfillment) { Spree::Fulfillment.create!(order: order, stock_location: spree_stock_locations(:warehouse)) }

    before do
      fulfillment.fulfillment_items.create!(order: order, line_item: line_item, variant: variant, quantity: 3)
    end

    it 'creates one link per digital asset per unit of quantity' do
      provider.create_fulfillment(fulfillment)

      expect(line_item.digital_links.reload.group(:digital_asset_id).count.values).to eq([3, 3])
    end

    it 'is idempotent' do
      provider.create_fulfillment(fulfillment)
      expect { provider.create_fulfillment(fulfillment) }.not_to change { line_item.digital_links.reload.count }
    end

    it 'tops up missing links only' do
      provider.create_fulfillment(fulfillment)
      line_item.digital_links.reload.first.destroy!

      expect { provider.create_fulfillment(fulfillment) }.to change { line_item.digital_links.reload.count }.by(1)
    end
  end
end
