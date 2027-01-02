require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Orders::StoreCreditsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let(:customer) { spree_customers(:jane) }
  let!(:order) { spree_orders(:draft).tap { |order| order.update!(customer: customer) } }
  let!(:store_credit) { create_store_credit(store: store, customer: customer, amount: 50.00) }
  let!(:store_credit_payment_method) { Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit 1', auto_capture: true) }

  before { request.headers.merge!(headers) }

  describe 'POST #create' do
    it 'applies store credit to the order' do
      post :create, params: { order_id: order.prefixed_id }, as: :json

      expect(response).to have_http_status(:created)
      expect(order.reload.payments.store_credits.any?).to be true
    end

    context 'with explicit amount' do
      it 'applies up to the requested amount' do
        post :create, params: { order_id: order.prefixed_id, amount: '5.00' }, as: :json

        expect(response).to have_http_status(:created)
        applied = order.reload.payments.store_credits.sum(:amount)
        expect(applied).to eq(5.00)
      end
    end

    context 'with an amount in cents' do
      it 'applies it exactly' do
        post :create, params: { order_id: order.prefixed_id, amount: '12.34' }, as: :json

        expect(response).to have_http_status(:created)
        expect(order.reload.payments.store_credits.sum(:amount)).to eq(BigDecimal('12.34'))
      end
    end

    context 'when explicit amount exceeds available balance' do
      it 'caps at the available store credit balance' do
        post :create, params: { order_id: order.prefixed_id, amount: '9999.99' }, as: :json

        expect(response).to have_http_status(:created)
        applied = order.reload.payments.store_credits.sum(:amount)
        # Available balance ($50), capped at order outstanding ($110), so $50 applies
        expect(applied).to eq(store_credit.amount)
      end
    end

    context 'when the customer has no store credit balance' do
      let(:customer) { spree_customers(:sam) }
      let!(:store_credit) { nil }

      it 'returns 422' do
        post :create, params: { order_id: order.prefixed_id }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
      end

      it 'says the customer has no store credit' do
        post :create, params: { order_id: order.prefixed_id }, as: :json

        expect(json_response['error']['message']).to eq(
          I18n.t('spree.error_user_does_not_have_any_store_credits')
        )
      end
    end

    context 'when the customer has a store credit that is fully used' do
      let!(:store_credit) { create_store_credit(store: store, customer: customer, amount: 50.00, amount_used: 50.00) }

      it 'returns 422 with a message rather than an empty one' do
        post :create, params: { order_id: order.prefixed_id }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['message']).to eq(I18n.t('spree.store_credit_not_applied'))
      end
    end

    context 'when the order has no customer' do
      let!(:order) { spree_orders(:other_draft).tap { |order| order.update!(customer: nil) } }

      it 'returns 422 (no customer means no store credit)' do
        post :create, params: { order_id: order.prefixed_id }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
      end
    end

    context 'when order belongs to a different store' do
      let!(:other_store) { spree_stores(:other) }
      let!(:order) do
        Spree::Order.create!(email: 'buyer@example.com', store: other_store).
          tap { |legacy| legacy.update_column(:customer_id, customer.id) }
      end

      it 'returns 404' do
        post :create, params: { order_id: order.prefixed_id }, as: :json

        expect(response).to have_http_status(:not_found)
      end
    end
  end

  describe 'DELETE #destroy' do
    context 'when store credit was applied' do
      before do
        Spree.store_credit_apply_service.call(order: order)
      end

      it 'removes store credit from the order' do
        delete :destroy, params: { order_id: order.prefixed_id }, as: :json

        expect(response).to have_http_status(:no_content)
        expect(order.reload.payments.store_credits.valid).to be_empty
      end
    end

    context 'when no store credit was applied' do
      it 'returns 204 (idempotent)' do
        delete :destroy, params: { order_id: order.prefixed_id }, as: :json

        expect(response).to have_http_status(:no_content)
      end
    end
  end

  describe 'API-key scope enforcement' do
    let(:headers) { { 'x-spree-api-key' => api_key.plaintext_token } }

    context 'with a key holding only write_store_credits' do
      let(:api_key) { create_api_key(name: 'API key 1', store: store, scopes: ['write_store_credits']) }

      it 'forbids applying store credit to the order' do
        post :create, params: { order_id: order.prefixed_id }, as: :json

        expect(response).to have_http_status(:forbidden)
        expect(json_response['error']['details']['required_scope']).to eq('write_orders')
      end
    end

    context 'with a key holding only write_orders' do
      let(:api_key) { create_api_key(name: 'API key 2', store: store, scopes: ['write_orders']) }

      it 'forbids spending the customer\'s store credit' do
        post :create, params: { order_id: order.prefixed_id }, as: :json

        expect(response).to have_http_status(:forbidden)
        expect(json_response['error']['details']['required_scope']).to eq('write_store_credits')
      end
    end

    context 'with a key holding write_orders and write_store_credits' do
      let(:api_key) { create_api_key(name: 'API key 2', store: store, scopes: %w[write_orders write_store_credits]) }

      it 'allows applying store credit to the order' do
        post :create, params: { order_id: order.prefixed_id }, as: :json

        expect(response).to have_http_status(:created)
      end
    end
  end

  describe 'staff permission enforcement' do
    let(:staff) do
      Spree.admin_user_class.create!(email: 'order-desk@example.com', password: 'secret123').tap do |user|
        Spree::RoleUser.create!(user: user, role: Spree::Role.create!(name: 'order_desk', permissions: %w[write_orders], resource: store))
      end
    end
    let(:headers) do
      { 'Authorization' => "Bearer #{Spree::Api::V3::TestingSupport.generate_jwt(staff, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_ADMIN)}" }
    end

    it 'forbids a staff member who may edit orders but not store credits' do
      post :create, params: { order_id: order.prefixed_id }, as: :json

      expect(response).to have_http_status(:forbidden)
      expect(json_response['error']['details']['required_permission']).to eq('write_store_credits')
    end
  end
end
