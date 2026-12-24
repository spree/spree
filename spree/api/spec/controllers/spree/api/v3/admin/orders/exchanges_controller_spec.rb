require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Orders::ExchangesController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:order) { spree_orders(:shipped_pair) }
  let(:fulfillment_item) { order.fulfillment_items.first }
  let(:replacement) do
    Spree::Variant.create!(
      sku: 'SKU-1',
      prices: [{ currency: 'USD', amount: 19.99 }],
      product: fulfillment_item.variant.product
    )
  end

  def open_exchange(received_quantity: 0, **attributes)
    Spree::Exchange.create!(
      order: order, store: store, stock_location: spree_stock_locations(:warehouse),
      exchange_line_items_attributes: [{
        fulfillment_item: fulfillment_item, line_item: fulfillment_item.line_item, new_variant: replacement,
        quantity: 1, received_quantity: received_quantity
      }],
      **attributes
    )
  end

  def received_exchange
    open_exchange(status: 'received', approved_at: 1.day.ago, received_at: Time.current, received_quantity: 1)
  end

  before { request.headers.merge!(headers) }

  describe 'POST #create' do
    it 'opens an exchange' do
      post :create, params: {
        order_id: order.prefixed_id,
        memo: 'Wrong size',
        items: [{
          fulfillment_item_id: fulfillment_item.prefixed_id,
          new_variant_id: replacement.prefixed_id,
          quantity: 1
        }]
      }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['status']).to eq('requested')
      expect(json_response['number']).to start_with('EX')
    end

    it 'rejects exchanging an item for itself' do
      post :create, params: {
        order_id: order.prefixed_id,
        items: [{
          fulfillment_item_id: fulfillment_item.prefixed_id,
          new_variant_id: fulfillment_item.variant.prefixed_id,
          quantity: 1
        }]
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe 'GET #index' do
    it 'lists exchanges on the order' do
      open_exchange

      get :index, params: { order_id: order.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].length).to eq(1)
    end
  end

  describe 'PATCH #update' do
    let(:exchange) { open_exchange }

    it "refuses another store's reason or warehouse" do
      other_store = spree_stores(:other)

      patch :update, params: { order_id: order.prefixed_id, id: exchange.prefixed_id,
                               reason_id: Spree::ReturnReason.create!(
                                 name: 'Return Reason 1',
                                 store: other_store
                               ).prefixed_id }, as: :json
      expect(response).to have_http_status(:not_found)

      patch :update, params: { order_id: order.prefixed_id, id: exchange.prefixed_id,
                               stock_location_id: Spree::StockLocation.create!(
                                 name: 'Location 1',
                                 country_code: 'US',
                                 state_code: 'NY',
                                 active: true,
                                 backorderable_default: true,
                                 propagate_all_variants: false,
                                 store: other_store
                               ).prefixed_id }, as: :json
      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'PATCH #approve' do
    it 'approves a requested exchange' do
      exchange = open_exchange

      patch :approve, params: { order_id: order.prefixed_id, id: exchange.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['status']).to eq('approved')
    end
  end

  describe 'PATCH #receive' do
    it 'records a partial receipt' do
      exchange = open_exchange(status: 'approved', approved_at: Time.current)
      line = exchange.exchange_line_items.first

      patch :receive, params: {
        order_id: order.prefixed_id,
        id: exchange.prefixed_id,
        items: [{ exchange_line_item_id: line.prefixed_id, quantity: 1, resellable: false }]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(line.reload.resellable).to be(false)
    end
  end

  describe 'PATCH #fulfill' do
    let(:exchange) { received_exchange }

    # Fulfilling settles money on the units that came back, so it takes the
    # refund authority whatever the announced difference says.
    context 'with a key that may handle orders but not refund them' do
      let(:secret_api_key) do
        Spree::ApiKey.create!(
          name: 'API key 1',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: %w[write_orders]
        )
      end
      let(:headers) { api_key_headers }

      it 'refuses to fulfill' do
        patch :fulfill, params: { order_id: order.prefixed_id, id: exchange.prefixed_id, refund_method: 'store_credit' }, as: :json

        expect(response).to have_http_status(:forbidden)
        expect(json_response['error']['details']['required_permission']).to eq('write_refunds')
        expect(exchange.reload).not_to be_fulfilled
      end
    end
  end

  describe 'PATCH #cancel' do
    it 'refuses an exchange already received' do
      exchange = received_exchange

      patch :cancel, params: { order_id: order.prefixed_id, id: exchange.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end
  end
end
