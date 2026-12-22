require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::CartsController, type: :controller do
  render_views

  include_context 'API v3 Admin authenticated'

  let(:customer) { create(:user) }
  let!(:abandoned) do
    create(:cart_with_line_items, store: store, email: 'buyer@example.com', customer: customer,
                                  bill_address: create(:address, firstname: 'Ada', lastname: 'Lovelace')).tap do |cart|
      cart.update_columns(created_at: 3.days.ago, updated_at: 25.hours.ago)
    end
  end
  let!(:guest) { create(:cart, store: store).tap { |cart| cart.update_columns(created_at: 2.days.ago, updated_at: 2.days.ago) } }
  let!(:active) { create(:cart, store: store, email: 'browsing@example.com').tap { |cart| cart.update_columns(updated_at: 23.hours.ago) } }
  let!(:completed) do
    create(:cart, store: store, email: 'done@example.com').tap { |cart| cart.update_columns(completed_at: 2.days.ago, updated_at: 2.days.ago) }
  end

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    it 'lists the open carts, newest started first, with their status' do
      get :index, params: { sort: '-created_at' }, as: :json

      expect(json_response['data'].map { |cart| [cart['id'], cart['status']] }).to eq(
        [[active.prefixed_id, 'active'], [guest.prefixed_id, 'abandoned'], [abandoned.prefixed_id, 'abandoned']]
      )
      expect(json_response['data'].last).to include(
        'email' => 'buyer@example.com',
        'name' => 'Ada Lovelace',
        'customer_id' => customer.prefixed_id,
        'total_quantity' => 1,
        'total' => Spree::Money::Rounding.format(abandoned.total, 'USD'),
        'currency' => 'USD'
      )
      expect(json_response['data'].last).not_to have_key('token')
    end

    it 'filters by status and by who can be contacted' do
      get :index, params: { q: { with_status: ['abandoned'], contactable: true } }, as: :json

      expect(json_response['data'].pluck('id')).to eq([abandoned.prefixed_id])
    end

    it "reads a signed-in customer's cart by the customer's email and name, and finds it by search" do
      member = create(:user, email: 'member@example.com', first_name: 'Grace', last_name: 'Hopper')
      cart = create(:cart, store: store, email: nil, customer: member, bill_address: nil, ship_address: nil)

      get :index, params: { q: { search: 'member@', contactable: true } }, as: :json

      expect(json_response['data'].pluck('id')).to eq([cart.prefixed_id])
      expect(json_response['data'].first).to include('email' => 'member@example.com', 'name' => 'Grace Hopper')
    end

    it "follows the store's abandoned-cart window" do
      allow(store).to receive(:preferred_abandoned_cart_after_hours).and_return(72)

      get :index, as: :json

      expect(json_response['data'].pluck('status').uniq).to eq(['active'])
    end

    it "never lists a completed cart or another store's, whatever the filters ask for" do
      create(:cart, store: create(:store), email: 'elsewhere@example.com')

      get :index, params: { q: { email_eq: 'done@example.com', completed_at_not_null: true } }, as: :json
      expect(json_response['data']).to be_empty

      get :index, as: :json
      expect(json_response['data'].pluck('id')).to contain_exactly(abandoned.prefixed_id, guest.prefixed_id, active.prefixed_id)
    end

    it 'does not filter on the cart token' do
      get :index, params: { q: { token_start: abandoned.token.first(3) } }, as: :json

      expect(json_response['data'].size).to eq(3)
    end

    it_behaves_like 'a list without N+1 queries' do
      subject { get :index, as: :json }
    end

    context 'with a key that may read orders' do
      let(:headers) { { 'x-spree-api-key' => create(:api_key, :secret, store: store, scopes: %w[read_orders]).plaintext_token } }

      it 'lists the carts' do
        get :index, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['data'].size).to eq(3)
      end
    end

    context 'with a key that may not read orders' do
      let(:headers) { { 'x-spree-api-key' => create(:api_key, :secret, store: store, scopes: %w[read_products]).plaintext_token } }

      it 'is refused' do
        get :index, as: :json

        expect(response).to have_http_status(:forbidden)
      end
    end

    context 'as a staff member who may read orders' do
      let(:api_key_headers) { {} }
      let(:admin_user) do
        create(:admin_user, :without_admin_role).tap do |user|
          create(:role_user, user: user, role: create(:role, name: 'Support', resource: store, permissions: %w[read_orders]))
        end
      end

      it 'lists the carts' do
        get :index, as: :json

        expect(json_response['data'].size).to eq(3)
      end
    end

    context 'as a staff member who may not read orders' do
      let(:api_key_headers) { {} }
      let(:admin_user) do
        create(:admin_user, :without_admin_role).tap do |user|
          create(:role_user, user: user, role: create(:role, name: 'Catalog', resource: store, permissions: %w[read_products]))
        end
      end

      it 'is refused' do
        get :index, as: :json

        expect(response).to have_http_status(:forbidden)
      end
    end
  end

  describe 'GET #index with the draft order list\'s filters' do
    let(:buyer) { create(:user) }
    let(:seller) { create(:seller, :approved, store: store) }
    let(:channel) { create(:channel, store: store) }
    let(:market) { create(:market, store: store) }
    let!(:target) do
      create(:cart_with_line_items, store: store, email: 'target@example.com', customer: buyer, po_number: 'PO-77',
                                    bill_address: create(:address, firstname: 'Grace', lastname: 'Hopper')).tap do |cart|
        cart.update_columns(channel_id: channel.id, market_id: market.id, currency: 'EUR', locale: 'de', total: 250)
        cart.line_items.first.update_columns(seller_id: seller.id)
      end
    end

    def filtered(query)
      get :index, params: { q: query }, as: :json
      json_response['data'].pluck('id')
    end

    it 'narrows by customer, sales channel and market' do
      expect(filtered(customer_id_eq: buyer.prefixed_id)).to eq([target.prefixed_id])
      expect(filtered(channel_id_in: [channel.prefixed_id])).to eq([target.prefixed_id])
      expect(filtered(market_id_in: [market.prefixed_id])).to eq([target.prefixed_id])
    end

    it 'narrows by a total range, currency, locale and PO number' do
      expect(filtered(total_gteq: '200', total_lteq: '300')).to eq([target.prefixed_id])
      expect(filtered(currency_eq: 'EUR')).to eq([target.prefixed_id])
      expect(filtered(locale_eq: 'de')).to eq([target.prefixed_id])
      expect(filtered(po_number_cont: 'PO-7')).to eq([target.prefixed_id])
    end

    it 'narrows by the shopping agent' do
      Spree::Cart.where(id: target.id).update_all(agent_user_agent: 'ExampleShopper/1.0')

      expect(filtered(agent_user_agent_cont: 'ExampleShopper')).to eq([target.prefixed_id])
    end

    it 'narrows by the billing name' do
      expect(filtered(bill_address_first_name_cont: 'Grace', bill_address_last_name_cont: 'Hopper')).to eq([target.prefixed_id])
    end

    it 'narrows by an item: its SKU, or a seller whose goods are in the cart' do
      sku = target.line_items.first.variant.sku

      expect(filtered(line_items_variant_sku_eq: sku)).to eq([target.prefixed_id])
      expect(filtered(line_items_seller_id_in: [seller.prefixed_id])).to eq([target.prefixed_id])
    end
  end

  describe 'GET #show' do
    it 'reads one open cart in full: who it is for, its items, totals and addresses' do
      line_item = abandoned.line_items.first

      get :show, params: { id: abandoned.prefixed_id }, as: :json

      expect(json_response).to include(
        'id' => abandoned.prefixed_id, 'status' => 'abandoned', 'customer_id' => customer.prefixed_id,
        'contact_email' => 'buyer@example.com', 'contact_name' => 'Ada Lovelace', 'accept_marketing' => false,
        'currency' => 'USD', 'item_total' => Spree::Money::Rounding.format(abandoned.item_total, 'USD'),
        'total' => Spree::Money::Rounding.format(abandoned.total, 'USD')
      )
      expect(json_response['items'].sole).to include(
        'id' => line_item.prefixed_id, 'name' => line_item.name, 'sku' => line_item.variant.sku, 'quantity' => line_item.quantity
      )
      expect(json_response['billing_address']).to include('first_name' => 'Ada', 'last_name' => 'Lovelace')
      expect(json_response).to include('tax_lines' => [], 'discounts' => [], 'fees' => [], 'metadata' => {})
      expect(json_response).not_to have_key('customer')
    end

    it 'expands the customer and the sales channel' do
      get :show, params: { id: abandoned.prefixed_id, expand: 'customer,channel' }, as: :json

      expect(json_response['customer']).to include('id' => customer.prefixed_id)
      expect(json_response['channel']).to include('id' => abandoned.channel.prefixed_id)
    end

    it 'never sends the cart token, the guest credential for an open cart' do
      get :show, params: { id: abandoned.prefixed_id }, as: :json

      expect(json_response['token']).to be_nil
      expect(response.body).not_to include(abandoned.token)
    end

    it "reports only what checkout recorded, never the customer's account choice" do
      customer.update!(accepts_email_marketing: true)

      get :show, params: { id: abandoned.prefixed_id }, as: :json
      expect(json_response['accept_marketing']).to be(false)

      abandoned.update_column(:accept_marketing, true)
      get :show, params: { id: abandoned.prefixed_id }, as: :json
      expect(json_response['accept_marketing']).to be(true)
    end

    it 'does not find a completed cart' do
      get :show, params: { id: completed.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end

    it "does not find another store's cart" do
      get :show, params: { id: create(:cart, store: create(:store)).prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end
end
