require 'spec_helper'

RSpec.describe Spree::PriceList, 'membership events', events: true do
  let(:store) { @default_store }
  let(:price_list) { create(:price_list, store: store) }
  let!(:product) { create(:product, store: store) }
  let!(:other_product) { create(:product, store: store) }

  before { Spree::Events.reset! }

  after { Spree::Events.reset! }

  def published(event_name)
    events = []
    Spree::Events.subscribe(event_name, async: false) { |event| events << event }
    Spree::Events.activate!
    yield
    events
  end

  describe 'adding products' do
    it 'announces one event per product that joined' do
      events = published('price_list_product.created') do
        price_list.add_products([product.id, other_product.id])
      end

      expect(events.size).to eq(2)
    end

    it "attributes the event to the list's own store" do
      events = published('price_list_product.created') { price_list.add_products([product.id]) }

      expect(events.first.store_id).to eq(store.id)
    end

    it 'says nothing for a product the list already prices' do
      price_list.add_products([product.id])

      events = published('price_list_product.created') { price_list.add_products([product.id]) }

      expect(events).to be_empty
    end

    it 'announces only the product that is new to the list' do
      price_list.add_products([product.id])

      events = published('price_list_product.created') do
        price_list.add_products([product.id, other_product.id])
      end

      expect(events.size).to eq(1)
    end

    it 'says nothing for a product the list prices only above quantity one' do
      price_list.add_products([product.id])
      price_list.prices.where(min_quantity: 1).delete_all
      create(:price, variant: product.default_variant, price_list: price_list, min_quantity: 6, amount: 5)

      events = published('price_list_product.created') { price_list.add_products([product.id]) }

      expect(events).to be_empty
    end
  end

  describe 'removing products' do
    before { price_list.add_products([product.id, other_product.id]) }

    it 'announces one event per product that left' do
      events = published('price_list_product.deleted') do
        price_list.remove_products([product.id, other_product.id])
      end

      expect(events.size).to eq(2)
    end

    it 'says nothing for a product the list never priced' do
      price_list.remove_products([product.id])

      events = published('price_list_product.deleted') { price_list.remove_products([product.id]) }

      expect(events).to be_empty
    end
  end

  describe 'through the catalog that owns the list' do
    let(:catalog) { create(:catalog, store: store, price_list: price_list) }

    it 'leaves the products the assortment brings to the catalog' do
      events = published('price_list_product.created') { catalog.add_products([product.id]) }

      expect(events).to be_empty
      expect(price_list.reload.product_ids).to eq([product.id])
    end

    it 'leaves the products the assortment takes away to the catalog' do
      catalog.add_products([product.id])

      events = published('price_list_product.deleted') { catalog.remove_products([product.id]) }

      expect(events).to be_empty
      expect(price_list.reload.product_ids).to be_empty
    end

    it 'still announces a product added to the owned list in its own right' do
      catalog

      events = published('price_list_product.created') { price_list.add_products([product.id]) }

      expect(events.size).to eq(1)
    end
  end
end
