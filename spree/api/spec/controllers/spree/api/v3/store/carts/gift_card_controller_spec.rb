require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::Carts::GiftCardsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Store'

  let!(:order) { spree_carts(:filled).tap { |cart| cart.update!(customer: user) } }

  before do
    request.headers['X-Spree-Api-Key'] = api_key.token
    request.headers['Authorization'] = "Bearer #{jwt_token}"
  end

  describe 'POST #create' do
    let!(:gift_card) { Spree::GiftCard.create!(store: store, amount: 50, code: 'giftcard123') }

    it 'applies the gift card successfully' do
      post :create, params: { cart_id: order.prefixed_id, code: 'giftcard123' }

      expect(response).to have_http_status(:created)
      expect(json_response['id']).to start_with('cart_')
      expect(json_response['gift_card_total']).to be_present
      expect(json_response['amount_due']).to be_present
    end

    it 'is case insensitive' do
      post :create, params: { cart_id: order.prefixed_id, code: 'GIFTCARD123' }

      expect(response).to have_http_status(:created)
    end

    it 'returns error for non-existent gift card' do
      post :create, params: { cart_id: order.prefixed_id, code: 'NONEXISTENT' }

      expect(response).to have_http_status(:not_found)
      expect(json_response['error']).to be_present
    end

    it 'returns error for expired gift card' do
      gift_card.update!(expires_at: 1.day.ago)

      post :create, params: { cart_id: order.prefixed_id, code: 'giftcard123' }

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'returns error for redeemed gift card' do
      gift_card.update!(status: :redeemed, redeemed_at: Time.current, amount_used: gift_card.amount)

      post :create, params: { cart_id: order.prefixed_id, code: 'giftcard123' }

      expect(response).to have_http_status(:unprocessable_content)
    end

    context 'when the card is already held by the customer\'s other cart' do
      let!(:other_cart) do
        spree_carts(:other_filled).tap do |cart|
          cart.update!(customer: user)
          cart.line_items.first.update!(price: 50)
        end
      end

      before do
        other_cart.update_column(:total, 50)
        expect(Spree.gift_card_apply_workflow.call(gift_card: gift_card, order: other_cart)).to be_success
      end

      it 'moves the card onto this cart' do
        post :create, params: { cart_id: order.prefixed_id, code: 'giftcard123' }

        expect(response).to have_http_status(:created)
        expect(order.reload.gift_card).to eq(gift_card)
        expect(other_cart.reload.gift_card).to be_nil
      end
    end

    context 'when the other cart is being completed' do
      let!(:other_cart) do
        spree_carts(:other_filled).tap do |cart|
          cart.update!(customer: user)
          cart.line_items.first.update!(price: 50)
        end
      end

      before do
        other_cart.update_column(:total, 50)
        expect(Spree.gift_card_apply_workflow.call(gift_card: gift_card, order: other_cart)).to be_success
        other_cart.update_column(:completing_at, Time.current)
      end

      it 'refuses and tells the customer to retry' do
        post :create, params: { cart_id: order.prefixed_id, code: 'giftcard123' }

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']).to be_present

        expect(order.reload.gift_card).to be_nil
        expect(other_cart.reload.gift_card).to eq(gift_card)
      end
    end

    context 'on a cart that is otherwise ready to be placed' do
      let!(:order) { spree_carts(:ready_for_delivery).tap { |cart| cart.update!(customer: user) } }

      context 'when the card covers the whole basket' do
        let!(:gift_card) { Spree::GiftCard.create!(store: store, amount: order.total, code: 'giftcard123') }

        it 'leaves the customer on the payment step with nothing outstanding' do
          post :create, params: { cart_id: order.prefixed_id, code: 'giftcard123' }

          expect(response).to have_http_status(:created)
          expect(json_response['amount_due']).to eq('0.00')
          expect(json_response['current_step']).to eq('payment')
          expect(json_response['requirements']).to be_empty
        end
      end

      context 'when a balance remains' do
        let!(:gift_card) { Spree::GiftCard.create!(store: store, amount: order.total - 1, code: 'giftcard123') }

        it 'keeps asking for the rest of the money' do
          post :create, params: { cart_id: order.prefixed_id, code: 'giftcard123' }

          expect(response).to have_http_status(:created)
          expect(json_response['current_step']).to eq('payment')
          expect(json_response['requirements']).to include(a_hash_including('field' => 'payment'))
        end
      end
    end

    context 'with guest spree token' do
      let(:guest_order) { spree_carts(:other_filled).tap { |cart| cart.update!(customer: nil) } }

      before do
        request.headers['Authorization'] = nil
        request.headers['x-spree-token'] = guest_order.token
      end

      it 'allows access via spree token' do
        post :create, params: { cart_id: guest_order.prefixed_id, code: 'giftcard123' }

        expect(response).to have_http_status(:created)
      end
    end
  end

  describe 'DELETE #destroy' do
    let!(:gift_card) { Spree::GiftCard.create!(store: store, amount: 50, code: 'giftcard123') }

    context 'with an applied gift card' do
      before do
        order.apply_gift_card(gift_card)
      end

      it 'removes the gift card successfully' do
        delete :destroy, params: { cart_id: order.prefixed_id, id: gift_card.prefixed_id }

        expect(response).to have_http_status(:ok)
        expect(order.reload.gift_card).to be_nil
      end
    end

    context 'without an applied gift card' do
      it 'returns success (no-op)' do
        delete :destroy, params: { cart_id: order.prefixed_id, id: gift_card.prefixed_id }

        expect(response).to have_http_status(:ok)
      end
    end
  end
end
