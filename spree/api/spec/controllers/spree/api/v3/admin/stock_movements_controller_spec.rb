require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::StockMovementsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:stock_location) do
    Spree::StockLocation.first || Spree::StockLocation.create!(
      name: 'Location 1',
      country_code: 'US',
      state_code: 'NY',
      active: true,
      backorderable_default: true,
      propagate_all_variants: false
    )
  end
  let!(:variant) { spree_variants(:large_mug) }
  let!(:movement) { stock_location.adjust(variant, 3, reason: 'Cycle count') }

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    it 'returns the stock ledger' do
      get :index, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].map { |m| m['id'] }).to include(movement.prefixed_id)
    end

    it 'exposes the kind, the reason and the cause keys' do
      get :index, as: :json

      row = json_response['data'].find { |m| m['id'] == movement.prefixed_id }
      expect(row['kind']).to eq('adjusted')
      expect(row['reason']).to eq('Cycle count')
      expect(row).to have_key('fulfillment_id')
      expect(row).to have_key('order_id')
      expect(row).not_to have_key('originator_type')
      expect(row).not_to have_key('originator_id')
    end

    it 'carries the fulfillment and its order on an allocation' do
      order = spree_orders(:ready_to_ship)
      fulfillment = order.fulfillments.first
      allocated_variant = fulfillment.fulfillment_items.first.variant
      allocation = fulfillment.stock_location.allocate(allocated_variant, 1, fulfillment)

      get :index, params: { q: { kind_eq: 'allocated' } }, as: :json

      row = json_response['data'].find { |m| m['id'] == allocation.prefixed_id }
      expect(row['fulfillment_id']).to eq(fulfillment.prefixed_id)
      expect(row['order_id']).to eq(order.prefixed_id)
      expect(row['order_number']).to eq(order.number)
    end

    it 'filters by kind' do
      get :index, params: { q: { kind_eq: 'shipped' } }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data']).to be_empty
    end

    # The two filters the dashboard's history panels read through: a movement
    # carries no variant or location of its own, so both reach through the
    # stock level (docs/plans/6.0-inventory-operations.md).
    it 'filters by variant, for the history panel on a product' do
      other_movement = stock_location.adjust(spree_variants(:large_hoodie), 2, reason: 'Cycle count')

      get :index, params: { q: { stock_level_variant_id_in: [variant.prefixed_id] } }, as: :json

      ids = json_response['data'].map { |m| m['id'] }
      expect(ids).to include(movement.prefixed_id)
      expect(ids).not_to include(other_movement.prefixed_id)
    end

    it 'filters by warehouse, for the activity panel on a stock location' do
      other_location = Spree::StockLocation.create!(
        name: 'Location 2',
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        store: store
      )
      other_movement = other_location.adjust(variant, 2, reason: 'Cycle count')

      get :index, params: { q: { stock_level_stock_location_id_eq: stock_location.prefixed_id } }, as: :json

      ids = json_response['data'].map { |m| m['id'] }
      expect(ids).to include(movement.prefixed_id)
      expect(ids).not_to include(other_movement.prefixed_id)
    end

    it 'carries the purchase order and the unit cost on a received row' do
      purchase_order = Spree::PurchaseOrder.create!(
        store: store, supplier: Spree::Supplier.create!(name: 'Fabric Mill', store: store),
        destination_location: spree_stock_locations(:warehouse),
        items_attributes: [{ variant: variant, quantity_ordered: 4, unit_cost: 9.5 }]
      )
      Spree::PurchaseOrders::MarkOrdered.call(purchase_order: purchase_order)
      Spree::PurchaseOrders::Receive.call(purchase_order: purchase_order)

      get :index, params: { q: { kind_eq: 'received' } }, as: :json

      row = json_response['data'].find { |m| m['purchase_order_id'] == purchase_order.prefixed_id }
      expect(row['purchase_order_number']).to eq(purchase_order.number)
      expect(row['unit_cost']).to eq('9.50')
    end

    # Deleting a warehouse keeps its history: the rows written at it still
    # list, still under its name.
    it 'keeps the movements of a deleted stock location' do
      deleted_location = Spree::StockLocation.create!(
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        name: 'Warehouse C'
      )
      deleted_movement = deleted_location.adjust(variant, 4, reason: 'Cycle count')
      deleted_location.destroy

      get :index, params: { q: { kind_eq: 'adjusted' } }, as: :json

      row = json_response['data'].find { |m| m['id'] == deleted_movement.prefixed_id }
      expect(row).to include('stock_location_id' => deleted_location.prefixed_id, 'stock_location_name' => 'Warehouse C')
    end

    # spree_stock_movements carries no store of its own, so tenancy is the walk
    # through stock level → variant → product → store.
    it 'excludes movements for another store\'s products' do
      other_store = spree_stores(:other)
      other_variant = Spree::Product.create!(
        name: 'Product 1',
        sku: 'PRODUCT-1',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        store: other_store
      ).default_variant
      other_movement = stock_location.adjust(other_variant, 1, reason: 'Cycle count')

      get :index, as: :json

      expect(json_response['data'].map { |m| m['id'] }).not_to include(other_movement.prefixed_id)
    end
  end

  describe 'GET #show' do
    it 'returns the movement' do
      get :show, params: { id: movement.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['id']).to eq(movement.prefixed_id)
    end

    it 'returns 404 for a movement belonging to another store' do
      other_store = spree_stores(:other)
      other_variant = Spree::Product.create!(
        name: 'Product 2',
        sku: 'PRODUCT-2',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        store: other_store
      ).default_variant
      other_movement = stock_location.adjust(other_variant, 1, reason: 'Cycle count')

      get :show, params: { id: other_movement.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'writes' do
    it 'has no create, update or destroy route' do
      expect { post :create, as: :json }.to raise_error(ActionController::UrlGenerationError)
      expect { delete :destroy, params: { id: movement.prefixed_id }, as: :json }.
        to raise_error(ActionController::UrlGenerationError)
    end
  end
end
