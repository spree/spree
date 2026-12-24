require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::Carts::StoreCreditsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Store'

  let!(:order) { spree_carts(:filled).tap { |cart| cart.update!(customer: user) } }
  let!(:store_credit_payment_method) { Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit 1', auto_capture: true) }
  let!(:store_credit) do
    Spree::StoreCredit.create!(
      currency: 'USD',
      created_by: spree_admin_users(:admin),
      customer: user,
      store: store,
      amount: 100
    )
  end

  before do
    request.headers['X-Spree-Api-Key'] = api_key.token
    request.headers['Authorization'] = "Bearer #{jwt_token}"
  end

  describe 'POST #create' do
    it 'applies store credit to the cart' do
      post :create, params: { cart_id: order.prefixed_id, amount: '10.00' }

      expect(response).to have_http_status(:ok)
      expect(json_response['id']).to start_with('cart_')
      expect(order.reload.payments.store_credits.count).to eq(1)
    end

    context 'with an amount' do
      it 'applies a decimal string exactly' do
        post :create, params: { cart_id: order.prefixed_id, amount: '5.05' }, as: :json

        expect(response).to have_http_status(:ok)
        expect(order.reload.payments.store_credits.sum(:amount)).to eq(BigDecimal('5.05'))
      end

      # 5.6 storefronts sent a number; it keeps working until 6.5.
      it 'still applies a JSON number exactly, with a deprecation warning' do
        expect(Spree::Deprecation).to receive(:warn).with(/JSON number is deprecated/)

        post :create, params: { cart_id: order.prefixed_id, amount: 5.05 }, as: :json

        expect(response).to have_http_status(:ok)
        expect(order.reload.payments.store_credits.sum(:amount)).to eq(BigDecimal('5.05'))
      end

      it 'refuses a localized amount' do
        post :create, params: { cart_id: order.prefixed_id, amount: '10,10' }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('invalid_money_format')
      end
    end

    context 'without available store credit' do
      let(:user_without_credit) { spree_customers(:jane) }
      let!(:order_without_credit) { spree_carts(:other_filled).tap { |cart| cart.update!(customer: user_without_credit) } }

      it 'returns an error' do
        jwt = Spree::Api::V3::TestingSupport.generate_jwt(user_without_credit)
        request.headers['Authorization'] = "Bearer #{jwt}"
        post :create, params: { cart_id: order_without_credit.prefixed_id, amount: 10 }

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']).to be_present
      end
    end

    # The token proves the caller holds the cart, not that the balance it
    # would spend is theirs.
    context 'as another customer holding the cart token' do
      let(:other_customer) { spree_customers(:jane) }

      before do
        request.headers['Authorization'] = "Bearer #{Spree::Api::V3::TestingSupport.generate_jwt(other_customer)}"
        request.headers['X-Spree-Token'] = order.token
      end

      it 'refuses to spend the owner\'s store credit' do
        post :create, params: { cart_id: order.prefixed_id, amount: '10.00' }, as: :json

        expect(response).to have_http_status(:forbidden)
        expect(order.reload.payments.store_credits).to be_empty
      end
    end

    context 'authentication' do
      it 'requires authentication' do
        request.headers['Authorization'] = nil

        post :create, params: { cart_id: order.prefixed_id, amount: 10 }

        expect(response).to have_http_status(:unauthorized)
      end
    end
  end

  describe 'DELETE #destroy' do
    it 'removes store credit and returns updated cart' do
      Spree.store_credit_apply_service.call(order: order, amount: 10)

      delete :destroy, params: { cart_id: order.prefixed_id }

      expect(response).to have_http_status(:ok)
      expect(json_response['id']).to start_with('cart_')
    end

    context 'authentication' do
      it 'requires authentication' do
        request.headers['Authorization'] = nil

        delete :destroy, params: { cart_id: order.prefixed_id }

        expect(response).to have_http_status(:unauthorized)
      end
    end
  end
end
