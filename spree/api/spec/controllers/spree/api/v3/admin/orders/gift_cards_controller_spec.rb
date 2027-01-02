require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Orders::GiftCardsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:order) { spree_orders(:draft) }
  let!(:gift_card) { Spree::GiftCard.create!(amount: 10, store: store) }
  let!(:store_credit_payment_method) { Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit 1', auto_capture: true) }

  before { request.headers.merge!(headers) }

  describe 'POST #create' do
    it 'applies the gift card to the order and returns the gift card' do
      post :create, params: { order_id: order.prefixed_id, code: gift_card.code }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['id']).to eq(gift_card.prefixed_id)
      expect(order.reload.gift_card).to eq(gift_card)
    end

    context 'when the code is provided in lowercase' do
      it 'matches case-insensitively' do
        post :create, params: { order_id: order.prefixed_id, code: gift_card.code.downcase }, as: :json

        expect(response).to have_http_status(:created)
      end
    end

    context 'when gift card code is unknown' do
      it 'returns 404' do
        post :create, params: { order_id: order.prefixed_id, code: 'UNKNOWN-CODE' }, as: :json

        expect(response).to have_http_status(:not_found)
      end
    end

    context 'when gift card belongs to a different store' do
      let!(:other_store) { spree_stores(:other) }
      let!(:gift_card) { Spree::GiftCard.create!(amount: 10, store: other_store) }

      it 'returns 404 (cross-store leakage prevented)' do
        post :create, params: { order_id: order.prefixed_id, code: gift_card.code }, as: :json

        expect(response).to have_http_status(:not_found)
      end
    end

    context 'when gift card is expired' do
      let!(:gift_card) { Spree::GiftCard.create!(amount: 10, store: store, expires_at: 1.day.ago) }

      it 'returns 422' do
        post :create, params: { order_id: order.prefixed_id, code: gift_card.code }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
      end
    end

    context 'when the caller may not update this expired card' do
      let!(:gift_card) { Spree::GiftCard.create!(amount: 10, store: store, expires_at: 1.day.ago) }

      before do
        allow(controller).to receive(:authorize!).and_call_original
        allow(controller).to receive(:authorize!).with(:update, gift_card).and_raise(CanCan::AccessDenied)
      end

      it 'refuses before telling it has expired' do
        post :create, params: { order_id: order.prefixed_id, code: gift_card.code }, as: :json

        expect(response).to have_http_status(:forbidden)
      end
    end

    context 'when gift card is fully redeemed' do
      let!(:gift_card) { Spree::GiftCard.create!(amount: 10, amount_used: 10, store: store, status: :redeemed, redeemed_at: Time.current) }

      it 'returns 422' do
        post :create, params: { order_id: order.prefixed_id, code: gift_card.code }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
      end
    end

    context 'when the order already has store credit applied (mutual exclusion)' do
      let(:customer) { spree_customers(:jane) }
      let!(:order) { spree_orders(:draft).tap { |order| order.update!(customer: customer) } }
      let!(:store_credit) { create_store_credit(store: store, customer: customer, amount: 100) }

      before { Spree.store_credit_apply_service.call(order: order) }

      it 'returns 422 (cannot mix gift card and store credit)' do
        post :create, params: { order_id: order.prefixed_id, code: gift_card.code }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
      end
    end

    context 'when gift card currency does not match order currency' do
      let!(:gift_card) { Spree::GiftCard.create!(amount: 10, store: store, currency: 'EUR') }

      it 'returns 422' do
        post :create, params: { order_id: order.prefixed_id, code: gift_card.code }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
      end
    end

    context 'when gift card is restricted to a specific user but order has none' do
      let(:gift_card_owner) { spree_customers(:jane) }
      let!(:gift_card) { Spree::GiftCard.create!(amount: 10, store: store, customer: gift_card_owner) }

      it 'returns 422' do
        post :create, params: { order_id: order.prefixed_id, code: gift_card.code }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
      end
    end

    context 'when gift card is restricted to a different user than the order' do
      let(:gift_card_owner) { spree_customers(:jane) }
      let(:order_customer) { spree_customers(:sam) }
      let!(:order) { spree_orders(:draft).tap { |order| order.update!(customer: order_customer) } }
      let!(:gift_card) { Spree::GiftCard.create!(amount: 10, store: store, customer: gift_card_owner) }

      it 'returns 422' do
        post :create, params: { order_id: order.prefixed_id, code: gift_card.code }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
      end

      it 'reports the refusal in prose rather than as the raw reason symbol' do
        post :create, params: { order_id: order.prefixed_id, code: gift_card.code }, as: :json

        expect(json_response['error']['message']).to eq(I18n.t('spree.gift_card_mismatched_customer'))
        expect(json_response['error']['message']).not_to include('gift_card_mismatched_customer')
      end
    end

    context 'when order belongs to a different store' do
      let!(:other_store) { spree_stores(:other) }
      let!(:order) { Spree::Order.create!(email: 'buyer@example.com', store: other_store) }

      it 'returns 404 from the parent order lookup' do
        post :create, params: { order_id: order.prefixed_id, code: gift_card.code }, as: :json

        expect(response).to have_http_status(:not_found)
      end
    end
  end

  describe 'DELETE #destroy' do
    before { order.update_column(:gift_card_id, gift_card.id) }

    it 'removes the gift card from the order' do
      delete :destroy, params: { order_id: order.prefixed_id, id: gift_card.prefixed_id }, as: :json

      expect(response).to have_http_status(:no_content)
      expect(order.reload.gift_card).to be_nil
    end

    context 'when the order has no gift card applied' do
      before { order.update_column(:gift_card_id, nil) }

      it 'still returns 204 (idempotent)' do
        delete :destroy, params: { order_id: order.prefixed_id, id: gift_card.prefixed_id }, as: :json

        expect(response).to have_http_status(:no_content)
      end
    end

    context 'when a card the caller may not update is applied while the request waits for the order' do
      let!(:other_card) { Spree::GiftCard.create!(amount: 10, store: store) }

      before do
        order.update_column(:gift_card_id, nil)
        allow(controller).to receive(:authorize!).and_call_original
        allow(controller).to receive(:authorize!).with(:update, other_card).and_raise(CanCan::AccessDenied)
        allow(controller).to receive(:with_order_lock).and_wrap_original do |original, &block|
          Spree::Order.where(id: order.id).update_all(gift_card_id: other_card.id)
          original.call(&block)
        end
      end

      it 'checks the card it would remove and leaves it applied' do
        delete :destroy, params: { order_id: order.prefixed_id, id: other_card.prefixed_id }, as: :json

        expect(response).to have_http_status(:forbidden)
        expect(order.reload.gift_card).to eq(other_card)
      end
    end
  end

  describe 'permission enforcement' do
    context 'with a key holding only write_orders' do
      let(:headers) { { 'x-spree-api-key' => create_api_key(name: 'Scoped key', store: store, scopes: %w[write_orders]).plaintext_token } }

      it 'forbids applying a gift card' do
        post :create, params: { order_id: order.prefixed_id, code: gift_card.code }, as: :json

        expect(response).to have_http_status(:forbidden)
        expect(json_response['error']['details']['required_scope']).to eq('write_gift_cards')
        expect(order.reload.gift_card).to be_nil
      end
    end

    context 'with a key holding only write_gift_cards' do
      let(:headers) { { 'x-spree-api-key' => create_api_key(name: 'Scoped key', store: store, scopes: %w[write_gift_cards]).plaintext_token } }

      it 'forbids applying a gift card' do
        post :create, params: { order_id: order.prefixed_id, code: gift_card.code }, as: :json

        expect(response).to have_http_status(:forbidden)
        expect(json_response['error']['details']['required_scope']).to eq('write_orders')
      end
    end

    context 'with a key holding write_orders and write_gift_cards' do
      let(:headers) do
        { 'x-spree-api-key' => create_api_key(name: 'Scoped key', store: store, scopes: %w[write_orders write_gift_cards]).plaintext_token }
      end

      it 'applies the gift card and returns its full code' do
        post :create, params: { order_id: order.prefixed_id, code: gift_card.code }, as: :json

        expect(response).to have_http_status(:created)
        expect(json_response['code']).to eq(gift_card.display_code)
      end
    end

    context 'as a staff member who may edit orders but not gift cards' do
      let(:staff) do
        Spree.admin_user_class.create!(email: 'order-desk@example.com', password: 'secret123').tap do |user|
          Spree::RoleUser.create!(user: user, role: Spree::Role.create!(name: 'order_desk', permissions: %w[write_orders], resource: store))
        end
      end
      let(:headers) do
        { 'Authorization' => "Bearer #{Spree::Api::V3::TestingSupport.generate_jwt(staff, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_ADMIN)}" }
      end

      it 'forbids applying a gift card' do
        post :create, params: { order_id: order.prefixed_id, code: gift_card.code }, as: :json

        expect(response).to have_http_status(:forbidden)
        expect(json_response['error']['details']['required_permission']).to eq('write_gift_cards')
      end
    end
  end
end
