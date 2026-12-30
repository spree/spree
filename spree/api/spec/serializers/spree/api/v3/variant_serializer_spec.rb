require 'spec_helper'

RSpec.describe Spree::Api::V3::VariantSerializer do
  use_record_fixtures

  let(:store) { @default_store }
  let(:product) { spree_products(:shirt) }
  let(:variant) { create_variant(sku: 'SKU-1', product: product) }
  let(:base_params) { { store: store, currency: 'USD' } }

  describe 'store serializer' do
    subject { described_class.new(variant, params: base_params).to_h }

    it 'includes standard attributes' do
      expect(subject).to include(
        'id' => variant.prefixed_id,
        'sku' => variant.sku,
        'product_id' => product.prefixed_id
      )
      expect(subject).to have_key('price')
    end

    it 'resolves returnable through the product' do
      product.update!(returnable: false)

      expect(described_class.new(variant.reload, params: base_params).to_h['returnable']).to be(false)
    end

    it 'does not include admin-only attributes' do
      expect(subject.keys).not_to include('cost_price', 'cost_currency', 'total_on_hand', 'deleted_at')
    end

    describe 'barcode' do
      it 'returns the barcode' do
        variant.update!(barcode: '0012345678905')

        expect(subject['barcode']).to eq('0012345678905')
      end

      it 'is null when the variant has none' do
        expect(subject).to include('barcode' => nil)
      end
    end

    describe 'purchasable' do
      before { variant.stock_levels.update_all(count_on_hand: 5, backorderable: false) }

      it 'is true for a variant in stock with a price' do
        expect(subject['purchasable']).to be true
      end

      # The cart refuses a variant with no price in its currency.
      it 'is false for a variant in stock with no price in the currency' do
        variant.prices.delete_all

        expect(described_class.new(variant.reload, params: base_params).to_h['purchasable']).to be false
      end

      it 'is true for a variant priced only by a price list the shopper gets' do
        price_list = Spree::PriceList.create!(name: 'Price List 1', status: 'active', store: store)
        Spree::Price.create!(variant: variant, currency: 'USD', amount: 50, price_list: price_list)
        variant.prices.base_prices.delete_all

        result = described_class.new(variant.reload, params: base_params.merge(price_list: price_list)).to_h

        expect(result['price']['amount'].to_f).to eq(50.0)
        expect(result['purchasable']).to be true
      end
    end

    describe 'original_price' do
      context 'without price list (base price only)' do
        it 'returns null when original_price equals calculated price' do
          expect(subject).to have_key('original_price')
          expect(subject['original_price']).to be_nil
        end
      end

      context 'with price list discount applied' do
        let(:price_list) { Spree::PriceList.create!(name: 'Price List 2', status: 'active', store: store) }
        let!(:price_list_price) { Spree::Price.create!(variant: variant, currency: 'USD', amount: 50.00, price_list: price_list) }

        before do
          # Set base price higher than price list price
          variant.prices.base_prices.find_by(currency: 'USD').update!(amount: 100.00)
        end

        it 'includes original_price when different from calculated price' do
          result = described_class.new(variant, params: base_params.merge(price_list: price_list)).to_h
          expect(result['original_price']).not_to be_nil
          expect(result['original_price']['amount'].to_f).to eq(100.0)
          expect(result['price']['amount'].to_f).to eq(50.0)
        end
      end
    end
  end
end

RSpec.describe Spree::Api::V3::Admin::VariantSerializer do
  use_record_fixtures

  let(:store) { @default_store }
  let(:product) { spree_products(:shirt) }
  let(:variant) { create_variant(sku: 'SKU-2', product: product) }
  let(:base_params) { { store: store, currency: 'USD' } }

  describe 'admin serializer' do
    subject { described_class.new(variant, params: base_params).to_h }

    it 'includes admin-only attributes' do
      expect(subject.keys).to include('cost_price', 'cost_currency', 'total_on_hand', 'deleted_at')
    end

    it 'includes prices array when included' do
      result = described_class.new(variant, params: base_params.merge(expand: ['prices'])).to_h
      expect(result['prices']).to be_an(Array)
    end
  end

  describe 'admin serializer' do
    it "shows the variant's own returnable, nil when it follows the product" do
      result = Spree::Api::V3::Admin::VariantSerializer.new(variant, params: base_params).to_h

      expect(result).to include('returnable' => nil)
    end
  end
end
