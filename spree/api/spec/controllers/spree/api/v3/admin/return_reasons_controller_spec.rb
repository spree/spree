require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::ReturnReasonsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:reason) { Spree::ReturnReason.create!(name: 'Wrong size') }

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    it 'returns return reasons' do
      get :index, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].map { |r| r['id'] }).to include(reason.prefixed_id)
    end

    it 'filters by active' do
      inactive = Spree::ReturnReason.create!(name: 'Retired reason', active: false)

      get :index, params: { q: { active_eq: false } }, as: :json

      ids = json_response['data'].map { |r| r['id'] }
      expect(ids).to include(inactive.prefixed_id)
      expect(ids).not_to include(reason.prefixed_id)
    end
  end

  # The reason lookup on create is scoped to current_store, so a reason id
  # from another store is simply not found rather than silently accepted.
  describe 'store scoping' do
    let!(:other_store_reason) { Spree::ReturnReason.create!(store: spree_stores(:other), name: 'Other store reason') }

    it 'excludes another store\'s reasons from the listing' do
      get :index, as: :json

      expect(json_response['data'].map { |r| r['id'] }).not_to include(other_store_reason.prefixed_id)
    end

    it 'cannot fetch another store\'s reason by id' do
      get :show, params: { id: other_store_reason.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'GET #show' do
    it 'returns the reason' do
      get :show, params: { id: reason.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['name']).to eq('Wrong size')
      expect(json_response['can_be_deleted']).to be(true)
    end
  end

  describe 'POST #create' do
    it 'creates a reason' do
      expect { post :create, params: { name: 'Changed my mind', active: true }, as: :json }.
        to change(Spree::ReturnReason, :count).by(1)

      expect(response).to have_http_status(:created)
      expect(json_response['name']).to eq('Changed my mind')
    end

    it 'rejects a blank name' do
      post :create, params: { name: '' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'rejects a duplicate name' do
      post :create, params: { name: reason.name }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe 'PATCH #update' do
    it 'updates the reason' do
      patch :update, params: { id: reason.prefixed_id, name: 'Too small' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(reason.reload.name).to eq('Too small')
    end
  end

  describe 'DELETE #destroy' do
    it 'deletes the reason' do
      expect { delete :destroy, params: { id: reason.prefixed_id }, as: :json }.
        to change(Spree::ReturnReason, :count).by(-1)
    end

    it 'refuses to delete a reason in use' do
      return_record = Spree::Return.create!(
        order: spree_orders(:shipped), store: store, stock_location: spree_stock_locations(:warehouse), reason: reason,
        return_line_items_attributes: [{
          fulfillment_item: spree_fulfillment_items(:shipped), line_item: spree_line_items(:shipped), quantity: 1
        }]
      )

      expect { delete :destroy, params: { id: reason.prefixed_id }, as: :json }.
        not_to change(Spree::ReturnReason, :count)

      expect(return_record.reload.reason).to eq(reason)
    end
  end
end
