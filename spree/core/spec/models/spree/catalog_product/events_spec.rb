require 'spec_helper'

RSpec.describe Spree::CatalogProduct, 'membership events', events: true do
  use_record_fixtures

  include ActiveJob::TestHelper

  let(:store) { @default_store }
  let(:catalog) { Spree::Catalog.create!(name: 'Wholesale Catalog 1', active: true, store: store) }
  let!(:product) { spree_products(:shirt) }
  let!(:other_product) { spree_products(:cap) }

  before { Spree::Events.reset! }
  after { Spree::Events.reset! }

  def published(*event_names)
    captured = Hash.new { |hash, key| hash[key] = [] }
    event_names.each do |name|
      Spree::Events.subscribe(name, async: false) { |event| captured[name] << event }
    end
    Spree::Events.activate!
    yield
    captured
  end

  describe 'adding products' do
    it 'announces one event per product that joined' do
      events = published('catalog_product.created') { catalog.add_products([product.id, other_product.id]) }

      expect(events['catalog_product.created'].size).to eq(2)
    end

    it "attributes the event to the catalog's own store" do
      events = published('catalog_product.created') { catalog.add_products([product.id]) }

      expect(events['catalog_product.created'].first.store_id).to eq(store.id)
    end

    it 'says nothing for a product already in the assortment' do
      catalog.add_products([product.id])

      events = published('catalog_product.created') { catalog.add_products([product.id]) }

      expect(events['catalog_product.created']).to be_empty
    end

    it 'says nothing for a product from another store' do
      foreign = Spree::Product.create!(
        name: 'Product 1',
        sku: 'PRODUCT-1',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        store: spree_stores(:other)
      )

      events = published('catalog_product.created') { catalog.add_products([foreign.id]) }

      expect(events['catalog_product.created']).to be_empty
    end
  end

  describe 'removing products' do
    before { catalog.add_products([product.id, other_product.id]) }

    it 'announces one event per product that left' do
      events = published('catalog_product.deleted') do
        catalog.remove_products([product.id, other_product.id])
      end

      expect(events['catalog_product.deleted'].size).to eq(2)
    end

    it 'says nothing for a product the assortment never held' do
      catalog.remove_products([product.id])

      events = published('catalog_product.deleted') { catalog.remove_products([product.id]) }

      expect(events['catalog_product.deleted']).to be_empty
    end
  end

  describe 'an owned price list' do
    let!(:price_list) { Spree::PriceList.create!(name: 'Price List 1', store: store, catalog: catalog) }

    it 'announces an addition once, as the catalog rather than as the list' do
      events = published('catalog_product.created', 'price_list_product.created') do
        catalog.add_products([product.id])
      end

      expect(events['catalog_product.created'].size).to eq(1)
      expect(events['price_list_product.created']).to be_empty
    end

    it 'announces a removal once, as the catalog rather than as the list' do
      catalog.add_products([product.id])

      events = published('catalog_product.deleted', 'price_list_product.deleted') do
        catalog.remove_products([product.id])
      end

      expect(events['catalog_product.deleted'].size).to eq(1)
      expect(events['price_list_product.deleted']).to be_empty
    end

    it 'still prices the products the silent cascade carried over' do
      catalog.add_products([product.id])

      expect(price_list.reload.product_ids).to eq([product.id])
    end

    it 'announces an addition made on the list itself as the catalog too' do
      events = published('catalog_product.created', 'price_list_product.created') do
        price_list.add_products([product.id])
      end

      expect(events['catalog_product.created'].size).to eq(1)
      expect(events['price_list_product.created']).to be_empty
    end
  end

  describe 'a standalone price list' do
    let!(:price_list) { Spree::PriceList.create!(name: 'Price List 2', store: store) }

    it 'announces its own additions, having no catalog to speak for it' do
      events = published('catalog_product.created', 'price_list_product.created') do
        price_list.add_products([product.id])
      end

      expect(events['price_list_product.created'].size).to eq(1)
      expect(events['catalog_product.created']).to be_empty
    end
  end

  it 'announces every membership the catalog takes with it' do
    catalog.add_products([product.id])

    events = published('catalog_product.deleted') { catalog.destroy }

    expect(events['catalog_product.deleted'].size).to eq(1)
  end

  it 'announces every membership the product takes with it' do
    catalog.add_products([product.id])

    events = published('catalog_product.deleted') { perform_enqueued_jobs { product.destroy } }

    expect(events['catalog_product.deleted'].size).to eq(1)
  end
end
