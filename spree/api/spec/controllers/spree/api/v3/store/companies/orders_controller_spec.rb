require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::Companies::OrdersController, type: :controller do
  render_views

  include_context 'API v3 Store authenticated'

  let(:company) { create(:company, store: store) }
  let(:division) { create(:company, store: store, kind: 'division', parent: company) }

  before do
    create(:company_membership, :admin, company: company, customer: user)
    request.headers.merge!(headers)
  end

  describe 'GET #index' do
    it 'lists completed purchases across the subtree, not just the node' do
      node_order = create(:completed_order_with_totals, store: store)
      node_order.update_columns(company_id: company.id)
      subtree_order = create(:completed_order_with_totals, store: store)
      subtree_order.update_columns(company_id: division.id)
      create(:completed_order_with_totals, store: store) # consumer order

      get :index, params: { company_id: company.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      ids = json_response['data'].map { |row| row['id'] }
      expect(ids).to contain_exactly(node_order.prefixed_id, subtree_order.prefixed_id)
    end

    it 'scopes a division to its own subtree' do
      parent_order = create(:completed_order_with_totals, store: store)
      parent_order.update_columns(company_id: company.id)

      get :index, params: { company_id: division.prefixed_id }, as: :json

      expect(json_response['data']).to be_empty
    end

    # Other members' orders: the buyer's gift card code and download links
    # are credentials, not company data.
    it "withholds another member's gift card code and download links" do
      order = create(:completed_order_with_totals, store: store)
      order.update_columns(company_id: company.id)
      gift_card = create(:gift_card, store: store, code: 'membercard1234')
      order.update_column(:gift_card_id, gift_card.id)
      create(:digital_link, line_item: order.line_items.first)

      get :index, params: { company_id: company.prefixed_id }, as: :json

      row = json_response['data'].first
      expect(row['gift_card']['code']).to eq('**********1234')
      expect(response.body).not_to include('MEMBERCARD1234')
      expect(row['items'].first).not_to have_key('digital_links')
    end

    it '404s a node without standing' do
      get :index, params: { company_id: create(:company, store: store).prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'GET #index as a Buyer' do
    it 'lists only their own orders' do
      buying_for = create(:company, store: store)
      create(:company_membership, company: buying_for, customer: user)
      own_order = create(:completed_order_with_totals, store: store, customer: user)
      own_order.update_columns(company_id: buying_for.id)
      create(:completed_order_with_totals, store: store).update_columns(company_id: buying_for.id)

      get :index, params: { company_id: buying_for.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].pluck('id')).to contain_exactly(own_order.prefixed_id)
    end
  end
end
