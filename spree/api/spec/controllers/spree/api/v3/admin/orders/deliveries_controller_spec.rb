require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Orders::DeliveriesController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:order) { spree_orders(:ready_to_ship) }
  let!(:fulfillment) { order.fulfillments.first }

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    it 'lists the consignments of the fulfillment' do
      get :index, params: { order_id: order.prefixed_id, fulfillment_id: fulfillment.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].first['tracking_number']).to eq(fulfillment.tracking)
      expect(json_response['data'].first['status']).to eq('pending')
    end
  end

  describe 'POST #create' do
    it 'records another consignment on the fulfillment' do
      post :create, params: {
        order_id: order.prefixed_id, fulfillment_id: fulfillment.prefixed_id,
        tracking_number: '1Z879E930346834440'
      }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['id']).to start_with('dlv_')
      expect(json_response['carrier']).to eq('ups')
      expect(json_response['carrier_name']).to eq('UPS')
      expect(fulfillment.reload.deliveries.count).to eq(2)
    end

    # A forwarder's PRO number belongs to a carrier the registry never heard
    # of and must still be enterable.
    it 'takes a free-text carrier and a pasted tracking link' do
      post :create, params: {
        order_id: order.prefixed_id, fulfillment_id: fulfillment.prefixed_id,
        tracking_number: 'PRO-4471923', carrier: 'Estes Freight',
        tracking_url: 'https://forwarder.example/PRO-4471923'
      }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['carrier']).to eq('Estes Freight')
      expect(json_response['tracking_url']).to eq('https://forwarder.example/PRO-4471923')
    end

    it 'refuses a duplicate number on the same fulfillment' do
      post :create, params: {
        order_id: order.prefixed_id, fulfillment_id: fulfillment.prefixed_id,
        tracking_number: fulfillment.tracking
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe 'PATCH #update' do
    it 'corrects the number and starts the carrier journey over' do
      delivery = fulfillment.deliveries.first
      delivery.update_columns(status: 'in_transit')

      patch :update, params: {
        order_id: order.prefixed_id, fulfillment_id: fulfillment.prefixed_id,
        id: delivery.prefixed_id, tracking_number: 'CORRECTED-1'
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['tracking_number']).to eq('CORRECTED-1')
      expect(json_response['status']).to eq('pending')
    end
  end

  describe 'DELETE #destroy' do
    it 'removes a hand-entered consignment' do
      delivery = fulfillment.deliveries.first

      delete :destroy, params: {
        order_id: order.prefixed_id, fulfillment_id: fulfillment.prefixed_id, id: delivery.prefixed_id
      }, as: :json

      expect(response).to have_http_status(:no_content)
      expect(Spree::Delivery.exists?(delivery.id)).to be(false)
    end

    it 'refuses one a label minted' do
      label = Spree::ShippingLabel.create!(owner: fulfillment, store: store, source: 'purchased', status: 'purchased', carrier: 'ups')
      Spree::Delivery.create!(owner: fulfillment, store: store, shipping_label: label, tracking_number: '1Z879E930346834440')

      delete :destroy, params: {
        order_id: order.prefixed_id, fulfillment_id: fulfillment.prefixed_id, id: label.delivery.prefixed_id
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end
    it 'refuses one that already arrived' do
      delivery = fulfillment.deliveries.first
      delivery.update_columns(status: 'delivered', delivered_at: Time.current)

      delete :destroy, params: {
        order_id: order.prefixed_id, fulfillment_id: fulfillment.prefixed_id, id: delivery.prefixed_id
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(Spree::Delivery.exists?(delivery.id)).to be(true)
    end

  end

  describe 'PATCH #mark_delivered' do
    before { Spree.fulfillment_fulfill_workflow.call(fulfillment: fulfillment) }

    it 'closes the consignment and rolls the fulfillment up' do
      patch :mark_delivered, params: {
        order_id: order.prefixed_id, fulfillment_id: fulfillment.prefixed_id,
        id: fulfillment.deliveries.first.prefixed_id
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['status']).to eq('delivered')
      expect(fulfillment.reload).to be_delivered
    end

    it 'leaves the fulfillment fulfilled while a sibling is still travelling' do
      Spree::Deliveries::Create.new.call(owner: fulfillment, tracking_number: 'BOX-2')

      patch :mark_delivered, params: {
        order_id: order.prefixed_id, fulfillment_id: fulfillment.prefixed_id,
        id: fulfillment.deliveries.first.prefixed_id
      }, as: :json

      expect(fulfillment.reload).to be_fulfilled
    end
  end

  # Every lookup runs through the store's own order, so an id from elsewhere
  # is missing rather than denied.
  it 'answers 404 for a fulfillment on another store order' do
    other = Spree::Order.create!(email: 'buyer@example.com', store: spree_stores(:other), status: 'placed', completed_at: Time.current)
    other.fulfillments.create!(stock_location: spree_stock_locations(:warehouse))

    get :index, params: { order_id: other.prefixed_id, fulfillment_id: other.fulfillments.first.prefixed_id }, as: :json

    expect(response).to have_http_status(:not_found)
  end

  describe 'permission enforcement' do
    let(:headers) { { 'x-spree-api-key' => create_api_key(name: 'Scoped key', store: store, scopes: scopes).plaintext_token } }
    let(:params) { { order_id: order.prefixed_id, fulfillment_id: fulfillment.prefixed_id, tracking_number: '1Z879E930346834440' } }

    context 'with a key holding only write_orders' do
      let(:scopes) { %w[write_orders] }

      it 'forbids recording a consignment' do
        expect { post :create, params: params, as: :json }.not_to change(Spree::Delivery, :count)

        expect(response).to have_http_status(:forbidden)
        expect(json_response['error']['details']['required_scope']).to eq('write_fulfillments')
      end
    end

    context 'with a key holding write_fulfillments' do
      let(:scopes) { %w[write_fulfillments] }

      it 'records a consignment' do
        post :create, params: params, as: :json

        expect(response).to have_http_status(:created)
      end
    end
  end
end
