require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::Carts::TokensController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Store'

  let!(:cart) { spree_carts(:filled).tap { |cart| cart.update!(customer: nil) } }
  let!(:old_token) { cart.token }

  before { request.headers['X-Spree-Api-Key'] = api_key.token }

  describe 'PATCH #update' do
    it 'replaces the token, so the old one no longer opens the cart' do
      request.headers['X-Spree-Token'] = old_token

      patch :update, params: { cart_id: cart.prefixed_id }

      expect(response).to have_http_status(:ok)
      expect(json_response['token']).to eq(cart.reload.token)
      expect(cart.token).not_to eq(old_token)
    end

    it 'records the handoff of a cart an agent created, once' do
      Spree::Cart.where(id: cart.id).update_all(agent_user_agent: 'ExampleAgent/1.0')
      request.headers['X-Spree-Token'] = old_token

      patch :update, params: { cart_id: cart.prefixed_id }

      handed_off_at = cart.reload.agent_handed_off_at
      expect(handed_off_at).to be_present

      request.headers['X-Spree-Token'] = cart.token
      patch :update, params: { cart_id: cart.prefixed_id }

      expect(cart.reload.agent_handed_off_at).to eq(handed_off_at)
    end

    it 'records no handoff for a cart no agent created' do
      request.headers['X-Spree-Token'] = old_token

      patch :update, params: { cart_id: cart.prefixed_id }

      expect(cart.reload.agent_handed_off_at).to be_nil
    end

    # The orders a completing cart becomes copy its token as it was.
    it 'refuses while a checkout holds the cart' do
      cart.update_columns(completing_at: Time.current)
      request.headers['X-Spree-Token'] = old_token

      patch :update, params: { cart_id: cart.prefixed_id }

      expect(response).to have_http_status(:conflict)
      expect(json_response['error']['code']).to eq('completion_in_progress')
      expect(cart.reload.token).to eq(old_token)
    end

    it 'refuses a cart completed while the request waited for the lock' do
      request.headers['X-Spree-Token'] = old_token
      allow_any_instance_of(Spree::Cart).to receive(:with_lock).and_wrap_original do |original, *args, &block|
        Spree::Cart.where(id: cart.id).update_all(completed_at: Time.current)
        original.call(*args, &block)
      end

      patch :update, params: { cart_id: cart.prefixed_id }

      expect(response).to have_http_status(:conflict)
      expect(Spree::Cart.find(cart.id).token).to eq(old_token)
    end

    it 'refuses a cart an account adopted while the request waited for the lock' do
      request.headers['X-Spree-Token'] = old_token
      customer = spree_customers(:jane)
      allow_any_instance_of(Spree::Cart).to receive(:with_lock).and_wrap_original do |original, *args, &block|
        Spree::Cart.where(id: cart.id).update_all(customer_id: customer.id)
        original.call(*args, &block)
      end

      patch :update, params: { cart_id: cart.prefixed_id }

      expect(response).not_to have_http_status(:ok)
      expect(Spree::Cart.find(cart.id).token).to eq(old_token)
    end

    it 'refuses a token that does not match' do
      request.headers['X-Spree-Token'] = 'not-the-token'

      patch :update, params: { cart_id: cart.prefixed_id }

      expect(response).to have_http_status(:forbidden)
      expect(cart.reload.token).to eq(old_token)
    end

    # The owner reaches their cart by session; without the token there is no
    # link to revoke, and no reason to let a session swap it.
    it 'refuses a signed-in owner who sends no token' do
      cart.update!(customer: user)
      request.headers['Authorization'] = "Bearer #{jwt_token}"

      patch :update, params: { cart_id: cart.prefixed_id }

      expect(response).to have_http_status(:forbidden)
      expect(cart.reload.token).to eq(old_token)
    end

    it 'does not reach a completed cart' do
      cart.update_columns(completed_at: Time.current)
      request.headers['X-Spree-Token'] = old_token

      patch :update, params: { cart_id: cart.prefixed_id }

      expect(response).to have_http_status(:not_found)
    end
  end
end
