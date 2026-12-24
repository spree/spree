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
      let!(:store_credit) do
        Spree::StoreCredit.create!(
          currency: 'USD',
          created_by: spree_admin_users(:admin),
          store: store,
          customer: customer,
          amount: 100
        )
      end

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
  end
end
