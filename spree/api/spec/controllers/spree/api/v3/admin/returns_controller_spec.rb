require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::ReturnsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:pending_return) { create_return(:shipped) }
  let!(:received) do
    create_return(:other_shipped, received_quantity: 1, status: 'received', approved_at: 1.day.ago, received_at: Time.current)
  end

  def create_return(name, store: self.store, received_quantity: 0, **attributes)
    Spree::Return.create!(
      order: spree_orders(name), store: store, stock_location: spree_stock_locations(:warehouse),
      return_line_items_attributes: [{
        fulfillment_item: spree_fulfillment_items(name), line_item: spree_line_items(name),
        quantity: 1, received_quantity: received_quantity
      }],
      **attributes
    )
  end

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    it 'lists returns across every order in the store' do
      get :index, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].map { |r| r['id'] }).
        to contain_exactly(pending_return.prefixed_id, received.prefixed_id)
    end

    # The whole point of the cross-order list: "what is awaiting receipt".
    it 'filters by status' do
      get :index, params: { q: { status_eq: 'received' } }, as: :json

      expect(json_response['data'].map { |r| r['id'] }).to eq([received.prefixed_id])
    end

    it 'does not leak another store' do
      spree_orders(:ready_to_ship).update_columns(store_id: spree_stores(:other).id)
      other = create_return(:ready_to_ship, store: spree_stores(:other))

      get :index, as: :json

      expect(json_response['data'].map { |r| r['id'] }).not_to include(other.prefixed_id)
    end
  end

  describe 'GET #show' do
    it 'returns one record' do
      get :show, params: { id: pending_return.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['number']).to eq(pending_return.number)
      expect(json_response).to include('labels', 'deliveries', 'documents')
    end

    context 'with a key that may read orders but not fulfillments' do
      let(:headers) { { 'x-spree-api-key' => create_api_key(name: 'Orders reader', store: store, scopes: %w[read_orders]).plaintext_token } }

      it 'leaves out the labels, their paperwork and the deliveries', :aggregate_failures do
        get :show, params: { id: pending_return.prefixed_id }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['id']).to eq(pending_return.prefixed_id)
        expect(json_response).not_to include('labels', 'deliveries', 'documents')
      end
    end
  end

  it 'does not expose a create route' do
    expect { post :create, params: {}, as: :json }.to raise_error(ActionController::UrlGenerationError)
  end
end
