require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::ProductSerializer do
  let(:store) { @default_store }
  let(:product) { create(:product) }
  let(:base_params) { { store: store, currency: 'USD' } }

  describe 'admin serializer' do
    subject { described_class.new(product, params: base_params).to_h }

    it 'includes admin-only attributes' do
      expect(subject.keys).to include('deleted_at', 'status', 'created_at', 'updated_at')
    end

    it 'includes all custom fields with storefront_visible when expanded' do
      public_def = create(:custom_field_definition, resource_type: 'Spree::Product')
      private_def = create(:custom_field_definition, :admin_only, resource_type: 'Spree::Product')
      create(:custom_field, resource: product, custom_field_definition: public_def, value: 'public')
      create(:custom_field, resource: product, custom_field_definition: private_def, value: 'private')

      result = described_class.new(product, params: base_params.merge(expand: ['custom_fields'])).to_h
      expect(result['custom_fields'].length).to eq(2)
      expect(result['custom_fields']).to all(have_key('storefront_visible'))
    end
  end

  # Dashboard lists render dozens of these at 40–48px; the original upload is
  # megabytes per page (#15385). Storefronts keep the original for cards.
  describe 'thumbnail_url' do
    let(:image) { create(:media, viewable: product) }

    before do
      image
      product.reload
    end

    it 'serves the small variant, not the original upload' do
      url = described_class.new(product, params: base_params).to_h['thumbnail_url']

      expect(url).to include('/representations/')
      expect(url).not_to include('/blobs/')
    end

    it 'leaves the Store API thumbnail on the original upload' do
      url = Spree::Api::V3::ProductSerializer.new(product, params: base_params).to_h['thumbnail_url']

      expect(url).to include('/blobs/')
    end

    it 'falls back to the original when the store has no small size configured' do
      allow(Spree::Config).to receive(:product_image_variant_sizes).and_return({ mini: [128, 128] })

      url = described_class.new(product, params: base_params).to_h['thumbnail_url']

      expect(url).to include('/blobs/')
    end
  end
end
