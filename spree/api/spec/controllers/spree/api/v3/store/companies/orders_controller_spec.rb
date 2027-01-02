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

    it 'says who placed each order, without repeating a query' do
      colleague = create_customer(email: 'colleague@example.com', first_name: 'Ada', last_name: 'Buyer')
      nameless = create_customer(email: 'nameless@example.com', first_name: nil, last_name: nil)
      spree_orders(:placed).update_columns(company_id: company.id, customer_id: user.id)
      spree_orders(:other_placed).update_columns(company_id: company.id, customer_id: colleague.id)
      spree_orders(:third_placed).update_columns(company_id: company.id, customer_id: nameless.id)

      get :index, params: { company_id: company.prefixed_id }, as: :json

      expect(json_response['data'].pluck('buyer')).to contain_exactly(
        { 'id' => user.prefixed_id, 'full_name' => user.full_name },
        { 'id' => colleague.prefixed_id, 'full_name' => 'Ada Buyer' },
        { 'id' => nameless.prefixed_id, 'full_name' => nil }
      )
    end

    it 'names no buyer for an order without an account' do
      spree_orders(:placed).update_columns(company_id: company.id, customer_id: nil)

      get :index, params: { company_id: company.prefixed_id }, as: :json

      expect(json_response['data'].sole).to include('buyer' => nil)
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

  describe 'GET #show' do
    let(:colleague) { create_customer(email: 'colleague@example.com', first_name: 'Ada', last_name: 'Buyer') }
    let!(:order) { spree_orders(:placed).tap { |order| order.update_columns(company_id: division.id, customer_id: colleague.id) } }

    def show(id, company: self.company)
      get :show, params: { company_id: company.prefixed_id, id: id }, as: :json
    end

    it "opens a colleague's order in a company below, naming who placed it" do
      show(order.prefixed_id)

      expect(response).to have_http_status(:ok)
      expect(json_response).to include(
        'id' => order.prefixed_id, 'company_id' => division.prefixed_id,
        'buyer' => { 'id' => colleague.prefixed_id, 'full_name' => 'Ada Buyer' }
      )
    end

    it 'opens it by the cart it was placed from' do
      cart = spree_carts(:filled)
      order.update_columns(cart_id: cart.id)

      show(cart.prefixed_id)

      expect(json_response['id']).to eq(order.prefixed_id)
    end

    it "withholds the buyer's gift card code and download links" do
      gift_card = Spree::GiftCard.create!(amount: 10, store: store, code: 'membercard1234')
      order.update_columns(gift_card_id: gift_card.id)
      Spree::DigitalLink.create!(
        digital_asset: Spree::DigitalAsset.create!(variant: spree_variants(:shirt), attachment: attachable_fixture('thinking-cat.jpg')),
        line_item: order.line_items.first
      )

      show(order.prefixed_id)

      expect(json_response['gift_card']['code']).to eq('**********1234')
      expect(json_response['items'].first).not_to have_key('digital_links')
    end

    it 'does not find an order outside the company' do
      parent_order = spree_orders(:other_placed).tap { |other| other.update_columns(company_id: company.id) }

      [parent_order, spree_orders(:third_placed)].each do |outside|
        show(outside.prefixed_id, company: division)

        expect(response).to have_http_status(:not_found)
        expect(json_response['error']['code']).to eq('order_not_found')
      end
    end

    it "does not find another store's order" do
      order.update_columns(store_id: spree_stores(:other).id)

      show(order.prefixed_id)

      expect(response).to have_http_status(:not_found)
    end

    it 'does not find an order that was never placed' do
      order.update_columns(completed_at: nil)

      show(order.prefixed_id)

      expect(response).to have_http_status(:not_found)
    end

    it '404s a company without standing' do
      stranger = Spree::Company.create!(name: 'Acme Corp 3', store: store)
      order.update_columns(company_id: stranger.id)

      show(order.prefixed_id, company: stranger)

      expect(response).to have_http_status(:not_found)
    end

    it 'needs a signed-in customer, even with the order token' do
      request.headers['Authorization'] = nil
      request.headers['x-spree-token'] = order.token

      show(order.prefixed_id)

      expect(response).to have_http_status(:unauthorized)
    end

    context 'as a Buyer' do
      before { user.company_memberships.sole.update!(role: company.buyer_role) }

      it "does not find a colleague's order" do
        show(order.prefixed_id)

        expect(response).to have_http_status(:not_found)
      end

      it 'opens their own' do
        order.update_columns(customer_id: user.id)

        show(order.prefixed_id)

        expect(json_response['buyer']['id']).to eq(user.prefixed_id)
      end
    end

    # Access follows the key, whatever the role is called.
    it 'opens it for a custom role holding only read_company_orders' do
      bookkeeper = company.roles.create!(name: 'Bookkeeper', permissions: %w[read_company_orders])
      user.company_memberships.sole.update!(role: bookkeeper)

      show(order.prefixed_id)

      expect(response).to have_http_status(:ok)
    end

    context 'with a checkout split between sellers' do
      let(:cart) { spree_carts(:filled) }
      let(:other_order) { spree_orders(:other_placed) }
      let!(:group) do
        Spree::OrderGroup.create!(store: store, cart: cart, customer: colleague, currency: 'USD', email: colleague.email).tap do |group|
          order.update_columns(order_group_id: group.id)
          other_order.update_columns(order_group_id: group.id, company_id: division.id, customer_id: colleague.id)
        end
      end

      it 'answers the group for its own id and for the cart, naming the buyer throughout' do
        [group.prefixed_id, cart.prefixed_id].each do |id|
          show(id)

          expect(json_response).to include('id' => group.prefixed_id, 'buyer' => a_hash_including('id' => colleague.prefixed_id))
          expect(json_response['orders'].pluck('id')).to contain_exactly(order.prefixed_id, other_order.prefixed_id)
          expect(json_response['orders'].map { |row| row['buyer']['id'] }.uniq).to eq([colleague.prefixed_id])
        end
      end

      it "withholds the buyer's credentials from every order in it" do
        gift_card = Spree::GiftCard.create!(amount: 10, store: store, code: 'membercard1234')
        other_order.update_columns(gift_card_id: gift_card.id)

        show(group.prefixed_id)

        expect(response.body).not_to include('MEMBERCARD1234')
        expect(json_response['orders'].flat_map { |row| row['items'] }).to all(satisfy { |item| !item.key?('digital_links') })
      end

      it "answers one seller's order for that order's id" do
        show(order.prefixed_id)

        expect(json_response['id']).to eq(order.prefixed_id)
      end

      context 'as a Buyer' do
        before do
          user.company_memberships.sole.update!(role: company.buyer_role)
          [order, other_order].each { |row| row.update_columns(customer_id: user.id) }
        end

        it 'opens the group of their own checkout' do
          group.update!(customer: user)

          show(group.prefixed_id)

          expect(json_response['id']).to eq(group.prefixed_id)
        end

        it "does not find a colleague's group, even once staff gave them its orders" do
          show(group.prefixed_id)
          expect(response).to have_http_status(:not_found)

          show(order.prefixed_id)
          expect(response).to have_http_status(:ok)
        end
      end

      it 'does not find a group holding an order the caller may not read' do
        other_order.update_columns(company_id: Spree::Company.create!(name: 'Acme Corp 3', store: store).id)

        show(group.prefixed_id)
        expect(response).to have_http_status(:not_found)

        show(order.prefixed_id)
        expect(response).to have_http_status(:ok)
      end
    end
  end
end
