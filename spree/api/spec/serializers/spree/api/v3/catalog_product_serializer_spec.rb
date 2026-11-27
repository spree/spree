require 'spec_helper'

RSpec.describe Spree::Api::V3::CatalogProductSerializer do
  let(:product) { create(:product) }
  let(:catalog) { create(:catalog) }
  let(:catalog_product) { Spree::CatalogProduct.create!(product: product, catalog: catalog) }

  subject(:payload) { described_class.new(catalog_product).to_h }

  it 'names both sides of the membership by prefixed id' do
    expect(payload['product_id']).to eq(product.prefixed_id)
    expect(payload['catalog_id']).to eq(catalog.prefixed_id)
  end

  it 'identifies the membership itself' do
    expect(payload['id']).to eq(catalog_product.prefixed_id)
    expect(payload['id']).to start_with('catp_')
  end

  it 'still names both sides once the catalog has gone' do
    membership = catalog_product
    Spree::Catalog.where(id: catalog.id).delete_all

    payload = described_class.new(Spree::CatalogProduct.new(
                                    id: membership.id, product_id: membership.product_id,
                                    catalog_id: membership.catalog_id
                                  )).to_h

    expect(payload['product_id']).to eq(product.prefixed_id)
    expect(payload['catalog_id']).to eq(catalog.prefixed_id)
  end

  it 'leaves an id nil when the column holds nothing' do
    payload = described_class.new(Spree::CatalogProduct.new).to_h

    expect(payload['product_id']).to be_nil
    expect(payload['catalog_id']).to be_nil
  end
end
