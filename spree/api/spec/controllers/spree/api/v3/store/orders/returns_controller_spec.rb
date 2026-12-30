require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::Orders::ReturnsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Store'

  let(:order) { spree_orders(:shipped).tap { |order| order.update!(customer: user) } }
  let(:fulfillment_item) { order.fulfillment_items.first }

  before do
    request.headers['X-Spree-Api-Key'] = api_key.token
    request.headers['Authorization'] = "Bearer #{jwt_token}"
  end

  def create_return(order)
    fulfillment_item = order.fulfillment_items.first
    Spree::Return.create!(
      order: order, store: store, stock_location: spree_stock_locations(:warehouse), memo: 'Item did not fit',
      return_line_items: [
        Spree::ReturnLineItem.new(
          fulfillment_item: fulfillment_item, line_item: fulfillment_item.line_item, variant: fulfillment_item.variant, quantity: 1
        )
      ]
    )
  end

  def create_label(return_record)
    Spree::ShippingLabel.create!(
      owner: return_record, store: store, source: 'purchased', status: 'purchased', carrier: 'ups', service: 'Ground',
      tracking_number: '1Z879E930346830001', external_id: 'shp_1', cost: 7.25, currency: 'USD', format: 'pdf',
      file: { io: StringIO.new("%PDF-1.4\n%label\n"), filename: 'label.pdf', content_type: 'application/pdf' }
    )
  end

  describe 'POST #create' do
    it 'lets a customer open a return on their own order' do
      post :create, params: {
        order_id: order.to_param,
        memo: 'Wrong size',
        items: [{ fulfillment_item_id: fulfillment_item.prefixed_id, quantity: 1 }]
      }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['status']).to eq('requested')
      expect(json_response['number']).to start_with('RET')
    end

    # The memo also holds staff notes, such as a cancellation reason.
    it 'does not expose staff-only fields to the customer' do
      post :create, params: {
        order_id: order.to_param,
        memo: 'Too small',
        items: [{ fulfillment_item_id: fulfillment_item.prefixed_id, quantity: 1 }]
      }, as: :json

      expect(json_response).not_to have_key('memo')
      expect(json_response).not_to have_key('metadata')
      expect(json_response).not_to have_key('created_at')
      expect(json_response).not_to have_key('created_by_id')
    end

    it 'rejects returning more than was fulfilled' do
      post :create, params: {
        order_id: order.to_param,
        items: [{ fulfillment_item_id: fulfillment_item.prefixed_id, quantity: 99 }]
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'refuses to return an item that has not shipped' do
      unshipped_order = spree_orders(:ready_to_ship).tap { |order| order.update!(customer: user) }

      expect do
        post :create, params: {
          order_id: unshipped_order.to_param,
          items: [{ fulfillment_item_id: unshipped_order.fulfillment_items.first.prefixed_id, quantity: 1 }]
        }, as: :json
      end.not_to change(Spree::Return, :count)

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include('has not shipped yet')
    end

    # Return eligibility is store policy, enforced through the hook rather
    # than in core.
    it 'surfaces a validate hook rejection' do
      Spree.hooks.register('returns.create.validate') { |workflow| workflow.reject!('Return window closed') }

      post :create, params: {
        order_id: order.to_param,
        items: [{ fulfillment_item_id: fulfillment_item.prefixed_id, quantity: 1 }]
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    ensure
      Spree.hooks.clear!
    end
  end

  describe 'GET #index' do
    it 'lists the customer own returns' do
      create_return(order)

      get :index, params: { order_id: order.to_param }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].length).to eq(1)
    end
  end

  describe 'GET #show' do
    it 'returns one record' do
      return_record = create_return(order)

      get :show, params: { order_id: order.to_param, id: return_record.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['id']).to eq(return_record.prefixed_id)
    end
  end

  describe 'retired reasons' do
    it 'refuses a reason the store has retired' do
      retired = Spree::ReturnReason.create!(name: 'Retired reason', store: store, active: false)

      post :create, params: {
        order_id: order.to_param,
        reason_id: retired.prefixed_id,
        items: [{ fulfillment_item_id: fulfillment_item.prefixed_id, quantity: 1 }]
      }, as: :json

      expect(response).to have_http_status(:not_found)
      expect(order.reload.returns).to be_empty
    end
  end

  describe 'authorization' do
    it 'does not expose another customer order' do
      other_order = spree_orders(:other_shipped).tap { |order| order.update!(customer: spree_customers(:jane)) }

      get :index, params: { order_id: other_order.to_param }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end
  describe 'GET #label' do
    let(:return_record) { create_return(order) }

    it 'streams the return label to the order customer' do
      create_label(return_record)

      get :label, params: { order_id: order.to_param, id: return_record.prefixed_id }

      expect(response).to have_http_status(:ok)
      expect(response.headers['Content-Disposition']).to include('attachment')
      expect(response.body).to include('%PDF')
    end

    it 'is missing when no label was bought' do
      get :label, params: { order_id: order.to_param, id: return_record.prefixed_id }

      expect(response).to have_http_status(:not_found)
    end

    # The label row is merchant data — cost, provider ids — so only the file
    # is ever reachable from the storefront.
    it 'never serializes the label onto the return' do
      create_label(return_record)

      get :show, params: { order_id: order.to_param, id: return_record.prefixed_id }, as: :json

      expect(json_response).not_to have_key('labels')
      expect(json_response).not_to have_key('shipping_labels')
    end
  end
end
