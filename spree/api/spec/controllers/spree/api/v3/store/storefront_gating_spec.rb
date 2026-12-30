require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::ProductsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Store'

  let!(:product) { spree_products(:shirt).tap { |product| product.update!(status: 'active') } }
  let(:channel) { store.default_channel }

  before do
    request.headers['X-Spree-Api-Key'] = api_key.token
    request.headers['X-Spree-Channel'] = channel.code
  end

  describe 'public storefront access (default)' do
    it 'shows prices to a guest' do
      get :index

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].first['price']).to be_present
    end
  end

  describe 'prices_hidden storefront access' do
    before { channel.update!(preferred_storefront_access: 'prices_hidden') }

    it 'nulls the price for a guest' do
      get :index

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].first['price']).to be_nil
    end

    it 'returns the price for an authenticated customer' do
      request.headers['Authorization'] = "Bearer #{jwt_token}"

      get :index

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].first['price']).to be_present
    end

    context 'with price filters and sorts' do
      let!(:expensive_product) do
        spree_products(:cap).tap do |product|
          product.update!(status: 'active', prices: [{ currency: 'USD', amount: 500 }])
        end
      end

      # Leaves two products to list.
      before { Spree::Product.where.not(id: [product, expensive_product]).update_all(status: 'draft') }

      def listed_ids(params)
        get :index, params: params
        expect(response).to have_http_status(:ok)
        json_response['data'].pluck('id')
      end

      it 'ignores them for a guest, whose listing would otherwise give the prices away' do
        all_ids = [product.prefixed_id, expensive_product.prefixed_id]

        expect(listed_ids(q: { price_gte: 100 })).to match_array(all_ids)
        expect(listed_ids(q: { price_gt: 100 })).to match_array(all_ids)
        expect(listed_ids(q: { name_or_price_eq: 500 })).to match_array(all_ids)
        expect(listed_ids(sort: 'price')).to eq(listed_ids(sort: '-price'))
      end

      it 'applies them for an authenticated customer' do
        request.headers['Authorization'] = "Bearer #{jwt_token}"

        expect(listed_ids(q: { price_gte: 100 })).to eq([expensive_product.prefixed_id])
        expect(listed_ids(sort: '-price').first).to eq(expensive_product.prefixed_id)
      end
    end
  end

  describe 'company_required storefront access' do
    before { channel.update!(preferred_storefront_access: 'company_required') }

    it 'lets a guest browse with prices null and a login_required reason' do
      get :index

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].first['price']).to be_nil
      expect(json_response['data'].first['pricing_access']).to eq('login_required')
    end

    it 'nulls prices for a customer without a company, naming company_required' do
      request.headers['Authorization'] = "Bearer #{jwt_token}"

      get :index

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].first['price']).to be_nil
      expect(json_response['data'].first['pricing_access']).to eq('company_required')
    end

    it 'shows prices to a member of an active company' do
      Spree::CompanyMembership.create!(company: Spree::Company.create!(name: 'Acme Corp 21', store: store), customer: user)
      request.headers['Authorization'] = "Bearer #{jwt_token}"

      get :index

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].first['price']).to be_present
      expect(json_response['data'].first['pricing_access']).to be_nil
    end

    it 'says a company is waiting for approval' do
      company = Spree::Company.create!(name: 'Acme Corp 24', store: store, status: 'pending')
      Spree::CompanyMembership.create!(company: company, customer: user)
      request.headers['Authorization'] = "Bearer #{jwt_token}"

      get :index

      expect(json_response['data'].first['price']).to be_nil
      expect(json_response['data'].first['pricing_access']).to eq('approval_pending')
    end

    it 'asks the customer who registered the company to confirm their email, whatever the page size' do
      stub_store_preferences(require_customer_email_confirmation: true)
      company = Spree::Company.create!(name: 'Acme Corp 25', store: store, registered_by: user)
      Spree::CompanyMembership.create!(company: company, customer: user)
      request.headers['Authorization'] = "Bearer #{jwt_token}"
      queries = 0
      counter = ->(*, payload) { queries += 1 if payload[:sql].include?('spree_company_memberships') }

      ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') { get :index, params: { limit: 1 } }
      for_one_product = queries
      queries = 0
      create_product(name: 'Product 25', store: store)
      ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') { get :index }

      expect(json_response['data'].size).to be > 1
      expect(json_response['data'].pluck('price', 'pricing_access').uniq).to eq([[nil, 'email_confirmation_required']])
      expect(queries).to eq(for_one_product)
    end

    it 'keeps prices null while the company is not policy-active' do
      company = Spree::Company.create!(name: 'Acme Corp 22', store: store)
      Spree::CompanyMembership.create!(company: company, customer: user)
      request.headers['Authorization'] = "Bearer #{jwt_token}"

      with_company_activation_policy(inactive: [company]) do
        get :index
      end

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].first['price']).to be_nil
      expect(json_response['data'].first['pricing_access']).to eq('company_required')
    end
  end

  describe 'pricing_access on the other postures' do
    it 'is null when prices are visible' do
      get :index

      expect(json_response['data'].first['pricing_access']).to be_nil
    end

    it 'is login_required for a prices_hidden guest' do
      channel.update!(preferred_storefront_access: 'prices_hidden')

      get :index

      expect(json_response['data'].first['pricing_access']).to eq('login_required')
    end
  end

  describe 'login_required storefront access' do
    before { channel.update!(preferred_storefront_access: 'login_required') }

    it 'rejects a guest with 401' do
      get :index

      expect(response).to have_http_status(:unauthorized)
    end

    it 'allows an authenticated customer' do
      request.headers['Authorization'] = "Bearer #{jwt_token}"

      get :index

      expect(response).to have_http_status(:ok)
    end
  end
end

RSpec.describe Spree::Api::V3::Store::CartsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Store'

  let(:channel) { store.default_channel }
  let(:guest_cart) { spree_orders(:empty).tap { |order| order.update!(channel: channel, customer: nil, email: 'guest@example.com') } }
  let(:user_cart) { spree_orders(:other_empty).tap { |order| order.update!(channel: channel, customer: user) } }

  before do
    request.headers['X-Spree-Api-Key'] = api_key.token
    request.headers['X-Spree-Channel'] = channel.code
  end

  describe 'guest checkout gating (Order#guest_checkout_disallowed?)' do
    context 'when the channel forbids guest checkout' do
      before { channel.update!(preferred_guest_checkout: false) }

      it 'blocks a cart with no registered user' do
        expect(guest_cart.guest_checkout_disallowed?).to be true
      end

      it 'allows a cart owned by a user' do
        expect(user_cart.guest_checkout_disallowed?).to be false
      end
    end

    context 'when the channel allows guest checkout' do
      before { channel.update!(preferred_guest_checkout: true) }

      it 'does not block a guest cart' do
        expect(guest_cart.guest_checkout_disallowed?).to be false
      end
    end

    context 'when the channel hides prices from guests but allows guest checkout' do
      before { channel.update!(preferred_storefront_access: 'prices_hidden', preferred_guest_checkout: true) }

      it 'still blocks a guest cart — a buyer who cannot see prices cannot check out' do
        expect(guest_cart.guest_checkout_disallowed?).to be true
      end
    end
  end

  describe 'POST #complete' do
    before do
      allow(controller).to receive(:find_cart!) { controller.instance_variable_set(:@cart, guest_cart) }
    end

    context 'when the channel forbids guest checkout' do
      before { channel.update!(preferred_guest_checkout: false) }

      it 'rejects a guest with 401 before attempting completion' do
        post :complete, params: { id: guest_cart.prefixed_id }

        expect(response).to have_http_status(:unauthorized)
      end
    end
  end
end

# OrdersController inherits Store::BaseController — proves the login gate now
# covers the BaseController branch, not just Store::ResourceController.
RSpec.describe Spree::Api::V3::Store::OrdersController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Store'

  let(:channel) { store.default_channel }

  before do
    request.headers['X-Spree-Api-Key'] = api_key.token
    request.headers['X-Spree-Channel'] = channel.code
  end

  describe 'company_required and receipts' do
    before { channel.update!(preferred_storefront_access: 'company_required') }

    # Money already taken is the buyer's record of purchase — the posture
    # protects catalog prices, never a receipt.
    it 'still shows a gated customer the totals of their own completed order' do
      order = spree_orders(:placed).tap { |order| order.update!(channel: channel, customer: user) }
      request.headers['Authorization'] = "Bearer #{jwt_token}"

      get :show, params: { id: order.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['total']).to be_present
      expect(json_response['items'].first['price']).to be_present
      expect(json_response['pricing_access']).to be_nil
    end
  end

  describe 'login_required gate' do
    before { channel.update!(preferred_storefront_access: 'login_required') }

    it 'rejects a guest with 401 before loading the order' do
      get :show, params: { id: 'order_missing' }

      expect(response).to have_http_status(:unauthorized)
    end

    it 'lets an authenticated customer through the gate' do
      request.headers['Authorization'] = "Bearer #{jwt_token}"

      get :show, params: { id: 'order_missing' }

      # Passes the gate; the missing order yields a non-401 (404) response.
      expect(response).not_to have_http_status(:unauthorized)
    end
  end
end

# CountriesController opts out via allow_guest_storefront_access! — reference
# data must stay reachable so the login flow works on a login_required channel.
RSpec.describe Spree::Api::V3::Store::CountriesController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Store'

  before do
    request.headers['X-Spree-Api-Key'] = api_key.token
    request.headers['X-Spree-Channel'] = store.default_channel.code
    store.default_channel.update!(preferred_storefront_access: 'login_required')
  end

  it 'stays open to guests despite login_required' do
    get :index

    expect(response).not_to have_http_status(:unauthorized)
  end
end
