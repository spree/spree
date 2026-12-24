require 'spec_helper'

RSpec.describe Spree::Api::V3::LineItemSerializer do
  use_record_fixtures

  let(:store) { @default_store }
  let(:product) { spree_products(:shirt) }
  let(:variant) { Spree::Variant.create!(sku: 'SKU-1', prices: [{ currency: 'USD', amount: 19.99 }], product: product) }
  let(:order) { spree_orders(:empty) }
  let(:line_item) { Spree::LineItem.create!(price: 10, order: order, variant: variant, quantity: 2) }
  let(:base_params) { { store: store, currency: 'USD' } }

  subject { described_class.new(line_item, params: base_params).to_h }

  describe 'serialized attributes' do
    it 'includes standard attributes' do
      expect(subject).to include(
        'id' => line_item.prefixed_id,
        'variant_id' => variant.prefixed_id,
        'quantity' => 2,
        'currency' => 'USD',
        'name' => product.name,
        'slug' => product.slug
      )
    end

    it 'includes price attributes' do
      expect(subject).to have_key('price')
      expect(subject).to have_key('display_price')
      expect(subject).to have_key('total')
      expect(subject).to have_key('display_total')
    end

    it 'includes adjustment attributes' do
      expect(subject).to have_key('adjustment_total')
      expect(subject).to have_key('display_adjustment_total')
      expect(subject).to have_key('discount_total')
      expect(subject).to have_key('display_discount_total')
    end

    it 'includes tax attributes' do
      expect(subject).to have_key('additional_tax_total')
      expect(subject).to have_key('display_additional_tax_total')
      expect(subject).to have_key('included_tax_total')
      expect(subject).to have_key('display_included_tax_total')
    end

    it 'does not include timestamps in Store API' do
      expect(subject).not_to have_key('created_at')
      expect(subject).not_to have_key('updated_at')
    end

    it 'includes option_values array' do
      expect(subject['option_values']).to be_an(Array)
    end
  end

  describe 'thumbnail_url' do
    context 'when variant has an image' do
      let(:image) { Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg')) }
      let(:variant) { Spree::Variant.create!(product: product, prices: [{ currency: 'USD', amount: 19.99 }], images: [image]) }

      before do
        variant.update_thumbnail!
      end

      it 'returns the variant thumbnail URL' do
        expect(subject['thumbnail_url']).to be_present
        expect(subject['thumbnail_url']).to include(image.attachment.filename.to_s)
      end
    end

    context 'when variant has no image but product has an image' do
      let(:image) { Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg')) }
      let(:variant) { product.default_variant }

      before do
        product.images << image
        product.update_thumbnail!
      end

      it 'returns the product thumbnail URL' do
        expect(subject['thumbnail_url']).to be_present
        expect(subject['thumbnail_url']).to include(image.attachment.filename.to_s)
      end
    end

    context 'when neither variant nor product has an image' do
      it 'returns nil' do
        expect(subject['thumbnail_url']).to be_nil
      end
    end
  end

  it 'does not expose metadata in Store API responses' do
    line_item.update!(metadata: { 'gift_note' => 'Happy Birthday!' })
    expect(subject).not_to have_key('metadata')
  end

  describe 'compare_at_amount' do
    context 'when variant has no compare_at_price' do
      it 'returns nil' do
        expect(subject['compare_at_amount']).to be_nil
      end
    end

    context 'when variant has compare_at_price' do
      before do
        variant.prices.first.update!(compare_at_amount: 29.99)
      end

      it 'returns the compare_at_amount as string' do
        expect(subject['compare_at_amount']).to be_present
      end
    end
  end

  describe 'seller' do
    let(:seller) { Spree::Seller.create!(store: store, name: 'Sparks Audio') }

    it 'exposes the seller id without an expand' do
      line_item.variant.product.update!(seller: seller)
      line_item.reload.save!

      result = described_class.new(line_item.reload, params: base_params).to_h

      expect(result['seller_id']).to eq(seller.prefixed_id)
      expect(result).not_to have_key('seller')
    end

    it 'is nil on a first-party line' do
      expect(subject['seller_id']).to be_nil
    end

    # The storefront gets the public profile, never how the marketplace runs
    # the seller.
    it 'embeds the public profile on expand' do
      line_item.variant.product.update!(seller: seller)
      line_item.reload.save!

      result = described_class.new(
        line_item.reload, params: base_params.merge(expand: ['seller'])
      ).to_h

      expect(result['seller']['name']).to eq('Sparks Audio')
      expect(result['seller']).not_to have_key('status')
      expect(result['seller']).not_to have_key('tax_remittance')
    end
  end
end
