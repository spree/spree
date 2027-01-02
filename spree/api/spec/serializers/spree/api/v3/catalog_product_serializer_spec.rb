require 'spec_helper'

RSpec.describe Spree::Api::V3::CatalogProductSerializer do
  use_record_fixtures

  let(:product) { spree_products(:shirt) }
  let(:catalog) { Spree::Catalog.create!(name: 'Wholesale Catalog 1', active: true) }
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
end
