require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::OrderGroupsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let(:seller) { Spree::Seller.create!(status: 'approved', terms_accepted_at: Time.current, store: store, name: 'Sparks Audio') }
  let!(:group) do
    Spree::OrderGroup.create!(
      customer: spree_customers(:jane),
      currency: 'USD',
      email: 'buyer@example.com',
      store: store
    )
  end
  let!(:first_party_order) { spree_orders(:empty).tap { |order| order.update!(order_group: group, total: 30) } }
  let!(:seller_order) { spree_orders(:other_empty).tap { |order| order.update!(order_group: group, seller: seller, total: 20) } }

  before { request.headers.merge!(headers) }

  describe 'payments' do
    before { create(:payment, order: nil, cart: nil, order_group: group, amount: 50) }

    it 'are included for a caller who may read payments' do
      get :show, params: { id: group.prefixed_id }

      expect(json_response['payments'].size).to eq(1)
    end

    context 'with a key that reads orders but not payments' do
      let(:headers) { { 'x-spree-api-key' => create(:api_key, :secret, store: store, scopes: %w[read_orders]).plaintext_token } }

      it 'are left out' do
        get :show, params: { id: group.prefixed_id }

        expect(response).to have_http_status(:ok)
        expect(json_response).not_to have_key('payments')
      end
    end
  end

  describe 'GET #index' do
    it 'lists the store’s groups' do
      get :index

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].size).to eq(1)
      expect(json_response['data'].first['number']).to eq(group.number)
    end

    it 'does not list another store’s groups' do
      Spree::OrderGroup.create!(
        customer: Spree.customer_class.create!(email: 'elsewhere@example.com', password: 'secret123', store: spree_stores(:other)),
        currency: 'USD',
        email: 'buyer@example.com',
        store: spree_stores(:other)
      )

      get :index

      expect(json_response['data'].size).to eq(1)
    end
  end

  describe 'GET #show' do
    it 'reports what the checkout came to and who it reached' do
      get :show, params: { id: group.prefixed_id }

      expect(response).to have_http_status(:ok)
      expect(BigDecimal(json_response['total'])).to eq(50)
      expect(json_response['seller_count']).to eq(1)
      expect(json_response['includes_first_party']).to be(true)
    end

    it 'nests the orders it holds' do
      get :show, params: { id: group.prefixed_id }

      numbers = json_response['orders'].map { |order| order['number'] }
      expect(numbers).to contain_exactly(first_party_order.number, seller_order.number)
    end

    it "expands each payment's method within a narrowed response" do
      payment = create_payment(response_code: 'BGS-1', order_group: group, amount: 50)

      get :show, params: { id: group.prefixed_id, fields: 'payments,number', expand: 'payments.payment_method' }

      expect(json_response['payments'].first['payment_method']['name']).to eq(payment.payment_method.name)
    end
  end

  # Read-only by routing: a group records a checkout that already happened.
  describe 'writes' do
    it 'has no create route' do
      expect { post :create, params: {} }.to raise_error(ActionController::UrlGenerationError)
    end

    it 'has no destroy route' do
      expect { delete :destroy, params: { id: group.prefixed_id } }.to raise_error(ActionController::UrlGenerationError)
    end
  end
end
