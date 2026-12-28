require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::Carts::DiscountCodesController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Store'

  let!(:order) { spree_carts(:filled).tap { |cart| cart.update!(customer: user) } }

  before do
    request.headers['X-Spree-Api-Key'] = api_key.token
    request.headers['Authorization'] = "Bearer #{jwt_token}"
  end

  # Ten off every item, or +amount+ off; with +minimum+, only for a cart of that much.
  def create_promotion(amount: 10, minimum: nil, **attributes)
    Spree::Promotion.create!(store: store, name: 'Promo', starts_at: 1.hour.ago, **attributes).tap do |promotion|
      Spree::Promotion::Actions::CreateItemAdjustments.create!(
        promotion: promotion, calculator: Spree::Calculator::FlatRate.new(preferred_amount: amount)
      )
      next unless minimum

      Spree::Promotion::Rules::ItemTotal.create!(
        promotion: promotion, preferred_operator_min: 'gte', preferred_operator_max: 'lte',
        preferred_amount_min: minimum, preferred_amount_max: minimum + 100
      )
    end
  end

  describe 'POST #create' do
    context 'with a standard promotion (single code)' do
      let!(:promotion) { create_promotion(code: 'SAVE10') }

      it 'applies the discount code successfully' do
        post :create, params: { cart_id: order.prefixed_id, code: 'SAVE10' }

        expect(response).to have_http_status(:created)
        expect(json_response['id']).to start_with('cart_')
      end

      it 'is case insensitive' do
        post :create, params: { cart_id: order.prefixed_id, code: 'save10' }

        expect(response).to have_http_status(:created)
      end

      it 'returns error for invalid discount code' do
        post :create, params: { cart_id: order.prefixed_id, code: 'INVALID' }

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']).to be_present
      end

      it 'returns error when discount is already applied' do
        order.coupon_code = 'SAVE10'
        Spree::PromotionHandler::Coupon.new(order).apply

        post :create, params: { cart_id: order.prefixed_id, code: 'SAVE10' }

        expect(response).to have_http_status(:unprocessable_content)
      end
    end

    context 'with a real code the cart does not qualify for yet' do
      let!(:promotion) do
        create_promotion(code: 'BIG50', kind: :coupon_code, minimum: 1_000_000, amount: 50)
      end

      it 'keeps the code pending without discount rows' do
        post :create, params: { cart_id: order.prefixed_id, code: 'BIG50' }

        expect(response).to have_http_status(:created)
        expect(order.reload.read_attribute(:coupon_code)).to eq('big50')
        expect(order.discounts.where(promotion_id: promotion.id)).to be_empty
      end

      it 'returns the rule message in warnings' do
        post :create, params: { cart_id: order.prefixed_id, code: 'BIG50' }

        warning = json_response['warnings'].sole
        expect(warning['code']).to eq('coupon_code_not_eligible')
        expect(warning['message']).to be_present
      end

      context 'from a batch of single-use codes' do
        let!(:promotion) do
          create_promotion(multi_codes: true, number_of_codes: 1, kind: :coupon_code, minimum: 1_000_000)
        end
        let(:coupon_code) { promotion.coupon_codes.first }

        it 'holds the code for the cart' do
          post :create, params: { cart_id: order.prefixed_id, code: coupon_code.code }

          expect(response).to have_http_status(:created)
          expect(coupon_code.reload.holder).to eq(order)
        end

        it 'refuses a code a cart in checkout holds' do
          coupon_code.update!(cart: Spree::Cart.create!(currency: 'USD', store: store, completing_at: Time.current))

          post :create, params: { cart_id: order.prefixed_id, code: coupon_code.code }

          expect(response).to have_http_status(:unprocessable_content)
          expect(json_response['error']['message']).to eq(I18n.t('spree.coupon_code_used'))
          expect(order.reload.read_attribute(:coupon_code)).to be_nil
        end
      end
    end

    context 'with a multi-code promotion' do
      let!(:promotion) do
        create_promotion(multi_codes: true, number_of_codes: 1)
      end
      let!(:coupon_code) { Spree::CouponCode.create!(promotion: promotion, code: 'multi1') }

      it 'applies the multi-code discount successfully' do
        post :create, params: { cart_id: order.prefixed_id, code: 'multi1' }

        expect(response).to have_http_status(:created)
        expect(json_response['id']).to start_with('cart_')
      end

      it 'holds the coupon code for the cart without using it up' do
        post :create, params: { cart_id: order.prefixed_id, code: 'multi1' }

        expect(coupon_code.reload.state).to eq('unused')
        expect(coupon_code.cart).to eq(order)
      end
    end

    context 'with a gift card code' do
      let!(:gift_card) { Spree::GiftCard.create!(store: store, amount: 50, code: 'giftcard123') }

      it 'does not apply gift cards (gift cards use dedicated endpoint)' do
        post :create, params: { cart_id: order.prefixed_id, code: 'giftcard123' }

        expect(response).to have_http_status(:unprocessable_content)
      end
    end

    context 'with expired promotion' do
      let!(:promotion) do
        create_promotion(code: 'EXPIRED', starts_at: 1.month.ago, expires_at: 1.day.ago)
      end

      it 'returns error' do
        post :create, params: { cart_id: order.prefixed_id, code: 'EXPIRED' }

        expect(response).to have_http_status(:unprocessable_content)
      end
    end

    context 'with guest spree token' do
      let(:guest_order) { spree_carts(:other_filled).tap { |cart| cart.update!(customer: nil) } }
      let!(:promotion) { create_promotion(code: 'GUEST10') }

      before do
        request.headers['Authorization'] = nil
        request.headers['x-spree-token'] = guest_order.token
      end

      it 'allows access via spree token' do
        post :create, params: { cart_id: guest_order.prefixed_id, code: 'GUEST10' }

        expect(response).to have_http_status(:created)
      end
    end
  end

  describe 'DELETE #destroy' do
    context 'with a standard promotion' do
      let!(:promotion) { create_promotion(code: 'REMOVE10') }

      before do
        order.coupon_code = 'REMOVE10'
        Spree::PromotionHandler::Coupon.new(order).apply
      end

      it 'removes the discount code successfully' do
        delete :destroy, params: { cart_id: order.prefixed_id, id: 'REMOVE10' }

        expect(response).to have_http_status(:ok)
        expect(order.reload.promotions).not_to include(promotion)
      end
    end

    context 'with non-existent discount code' do
      it 'returns error' do
        delete :destroy, params: { cart_id: order.prefixed_id, id: 'NONEXISTENT' }

        expect(response).to have_http_status(:unprocessable_content)
      end
    end
  end
end
