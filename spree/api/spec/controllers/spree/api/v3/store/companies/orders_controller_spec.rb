require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::Companies::OrdersController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Store authenticated'

  let(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }
  let(:division) { Spree::Company.create!(name: 'Acme Corp 2', store: store, kind: 'division', parent: company) }

  before do
    Spree::CompanyMembership.create!(company: company, customer: user, role: company.admin_role)
    request.headers.merge!(headers)
  end

  describe 'GET #index' do
    it 'lists completed purchases across the subtree, not just the node' do
      node_order = spree_orders(:placed)
      node_order.update_columns(company_id: company.id)
      subtree_order = spree_orders(:other_placed)
      subtree_order.update_columns(company_id: division.id)
      spree_orders(:third_placed) # consumer order

      get :index, params: { company_id: company.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      ids = json_response['data'].map { |row| row['id'] }
      expect(ids).to contain_exactly(node_order.prefixed_id, subtree_order.prefixed_id)
    end

    it 'scopes a division to its own subtree' do
      parent_order = spree_orders(:placed)
      parent_order.update_columns(company_id: company.id)

      get :index, params: { company_id: division.prefixed_id }, as: :json

      expect(json_response['data']).to be_empty
    end

    # Other members' orders: the buyer's gift card code and download links
    # are credentials, not company data.
    it "withholds another member's gift card code and download links" do
      order = spree_orders(:placed)
      order.update_columns(company_id: company.id)
      gift_card = Spree::GiftCard.create!(amount: 10, store: store, code: 'membercard1234')
      order.update_column(:gift_card_id, gift_card.id)
      Spree::DigitalLink.create!(
        digital_asset: Spree::DigitalAsset.create!(variant: spree_variants(:shirt), attachment: attachable_fixture('thinking-cat.jpg')),
        line_item: order.line_items.first
      )

      get :index, params: { company_id: company.prefixed_id }, as: :json

      row = json_response['data'].first
      expect(row['gift_card']['code']).to eq('**********1234')
      expect(response.body).not_to include('MEMBERCARD1234')
      expect(row['items'].first).not_to have_key('digital_links')
    end

    it '404s a node without standing' do
      get :index, params: { company_id: Spree::Company.create!(name: 'Acme Corp 3', store: store).prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'GET #index as a Buyer' do
    it 'lists only their own orders' do
      buying_for = Spree::Company.create!(name: 'Acme Corp 4', store: store)
      Spree::CompanyMembership.create!(company: buying_for, customer: user)
      own_order = spree_orders(:placed).tap { |order| order.update!(customer: user) }
      own_order.update_columns(company_id: buying_for.id)
      spree_orders(:other_placed).update_columns(company_id: buying_for.id)

      get :index, params: { company_id: buying_for.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].pluck('id')).to contain_exactly(own_order.prefixed_id)
    end
  end
end
