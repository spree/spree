require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::Carts::PaymentSessionsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Store'

  let(:order) { spree_carts(:filled).tap { |cart| cart.update!(customer: user) } }
  let(:payment_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 1') }
  let!(:payment_session) do
    Spree::PaymentSessions::Bogus.create!(
      external_id: 'bogus_1',
      status: 'pending',
      currency: 'USD',
      cart: order,
      order: nil,
      payment_method: payment_method,
      amount: order.total,
      external_data: { 'client_secret' => 'secret_123' }
    )
  end

  before do
    request.headers['X-Spree-Api-Key'] = api_key.token
    request.headers['Authorization'] = "Bearer #{jwt_token}"
  end

  describe 'POST #create' do
    it 'creates a payment session' do
      post :create, params: { cart_id: order.prefixed_id, payment_method_id: payment_method.prefixed_id }

      expect(response).to have_http_status(:created)
      expect(json_response['id']).to be_present
      expect(json_response['status']).to eq('pending')
      expect(json_response['payment_method_id']).to eq(payment_method.prefixed_id)
      expect(json_response['order_id']).to eq(order.prefixed_id)
    end

    it 'does not accept a staff-only payment method' do
      payment_method.update!(storefront_visible: false)

      post :create, params: { cart_id: order.prefixed_id, payment_method_id: payment_method.prefixed_id }

      expect(response).to have_http_status(:not_found)
    end

    it 'rejects a payment method unavailable for the cart' do
      allow_any_instance_of(payment_method.class).to receive(:available_for_order?).and_return(false)

      post :create, params: { cart_id: order.prefixed_id, payment_method_id: payment_method.prefixed_id }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('payment_method_unavailable')
    end

    it 'rejects a payment method a rule excludes from the cart' do
      Spree::PaymentMethodRules::CompanyRule.create!(payment_method: payment_method)

      post :create, params: { cart_id: order.prefixed_id, payment_method_id: payment_method.prefixed_id }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('payment_method_unavailable')
    end

    # Checkout would refuse the cart, and the money would be stranded on it.
    it 'refuses a cart naming a company its buyer has left' do
      company = Spree::Company.create!(name: 'Acme Corp 1', store: store)
      membership = Spree::CompanyMembership.create!(company: company, customer: user)
      order.update!(company: company)
      membership.destroy!

      expect do
        post :create, params: { cart_id: order.prefixed_id, payment_method_id: payment_method.prefixed_id }
      end.not_to change(Spree::PaymentSession, :count)

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('company_unavailable')
    end

    context 'on a channel that sells to companies only' do
      let(:create_session) { post :create, params: { cart_id: order.prefixed_id, payment_method_id: payment_method.prefixed_id } }

      before { order.channel.update!(preferred_storefront_access: 'company_required') }

      it 'refuses a buyer without an active company' do
        expect { create_session }.not_to change(Spree::PaymentSession, :count)

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('company_activation_required')
      end

      it 'asks a buyer with several companies to choose one' do
        ['Acme Corp 4', 'Acme Corp 5'].each do |name|
          Spree::CompanyMembership.create!(company: Spree::Company.create!(name: name, store: store), customer: user)
        end

        expect { create_session }.not_to change(Spree::PaymentSession, :count)

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('company_selection_required')
      end

      it 'takes payment from a member of an active company' do
        Spree::CompanyMembership.create!(company: Spree::Company.create!(name: 'Acme Corp 6', store: store), customer: user)

        create_session

        expect(response).to have_http_status(:created)
      end
    end

    it 'passes external_data to the gateway' do
      post :create, params: {
        cart_id: order.prefixed_id,
        payment_method_id: payment_method.prefixed_id,
        external_data: { channel: 'Web' }
      }

      expect(response).to have_http_status(:created)
      expect(json_response['external_data']).to include('channel' => 'Web')
    end

    context 'with spree token (guest)' do
      let(:guest_order) { spree_carts(:other_filled).tap { |cart| cart.update!(customer: nil) } }

      before { request.headers['Authorization'] = nil }

      it 'creates payment session with valid spree token' do
        request.headers['x-spree-token'] = guest_order.token
        post :create, params: { cart_id: guest_order.prefixed_id, payment_method_id: payment_method.prefixed_id }

        expect(response).to have_http_status(:created)
      end

      it 'returns forbidden without spree token' do
        post :create, params: { cart_id: guest_order.prefixed_id, payment_method_id: payment_method.prefixed_id }

        expect(response).to have_http_status(:forbidden)
      end
    end

    # A session on a customer's cart is opened against their gateway profile,
    # and what comes back can unlock their saved payment methods. The cart
    # token proves possession of the cart, not of the account.
    context "with only the cart token on a customer's cart" do
      before do
        request.headers['Authorization'] = nil
        request.headers['x-spree-token'] = order.token
      end

      it 'refuses to create a session' do
        expect do
          post :create, params: { cart_id: order.prefixed_id, payment_method_id: payment_method.prefixed_id }
        end.not_to change(Spree::PaymentSession, :count)

        expect(response).to have_http_status(:unauthorized)
      end

      it 'refuses to read a session' do
        get :show, params: { cart_id: order.prefixed_id, id: payment_session.prefixed_id }

        expect(response).to have_http_status(:unauthorized)
        expect(response.body).not_to include('secret_123')
      end

      it 'refuses to update a session' do
        patch :update, params: { cart_id: order.prefixed_id, id: payment_session.prefixed_id, amount: '50.00' }

        expect(response).to have_http_status(:unauthorized)
      end

      it 'refuses to complete a session' do
        patch :complete, params: { cart_id: order.prefixed_id, id: payment_session.prefixed_id, session_result: 'success' }

        expect(response).to have_http_status(:unauthorized)
        expect(payment_session.reload.status).to eq('pending')
      end
    end

    it "refuses another signed-in customer holding the cart's token" do
      request.headers['Authorization'] = "Bearer #{Spree::Api::V3::TestingSupport.generate_jwt(spree_customers(:jane))}"
      request.headers['x-spree-token'] = order.token

      post :create, params: { cart_id: order.prefixed_id, payment_method_id: payment_method.prefixed_id }

      expect(response).to have_http_status(:forbidden)
    end

    context 'error handling' do
      it 'returns not found for non-existent payment method' do
        post :create, params: { cart_id: order.prefixed_id, payment_method_id: 'pm_invalid' }

        expect(response).to have_http_status(:not_found)
      end
    end

    context 'when the cart is already completed' do
      before { order.update_columns(completed_at: Time.current) }

      it 'returns not found' do
        post :create, params: { cart_id: order.prefixed_id, payment_method_id: payment_method.prefixed_id }

        expect(response).to have_http_status(:not_found)
      end
    end
  end

  # Any caller can send external_data, so a method that offers agents no
  # handler takes no agent instrument on any call.
  describe 'an agent instrument' do
    let(:agent_instrument) { { handler_id: "example_#{payment_method.prefixed_id}", credential: { token: 'tok_123' } } }

    it 'is refused on every call to a method that offers agents nothing' do
      post :create, params: { cart_id: order.prefixed_id, payment_method_id: payment_method.prefixed_id,
                              external_data: { agent_instrument: agent_instrument } }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('agent_instrument_not_accepted')

      patch :update, params: { cart_id: order.prefixed_id, id: payment_session.to_param, external_data: { agent_instrument: agent_instrument } }

      expect(json_response['error']['code']).to eq('agent_instrument_not_accepted')

      patch :complete, params: { cart_id: order.prefixed_id, id: payment_session.to_param, external_data: { agent_instrument: agent_instrument } }

      expect(json_response['error']['code']).to eq('agent_instrument_not_accepted')
      expect(payment_session.reload).to be_pending
    end

    context 'when the method offers agents a handler' do
      let(:handler) do
        Spree::AgentPayments::Handler.new(name: 'com.example.payments', id: "example_#{payment_method.prefixed_id}", version: '2026-08-25')
      end

      before { allow_any_instance_of(payment_method.class).to receive(:offered_agent_payment_handlers).and_return([handler]) }

      it 'passes on an instrument for that handler' do
        post :create, params: { cart_id: order.prefixed_id, payment_method_id: payment_method.prefixed_id,
                                external_data: { agent_instrument: agent_instrument } }

        expect(response).to have_http_status(:created)
      end

      it "refuses an instrument naming another method's handler" do
        post :create, params: { cart_id: order.prefixed_id, payment_method_id: payment_method.prefixed_id,
                                external_data: { agent_instrument: agent_instrument.merge(handler_id: 'example_pm_other') } }

        expect(json_response['error']['code']).to eq('agent_instrument_not_accepted')
      end
    end

    it 'answers a replay on a paid session with its result' do
      payment_session.update_column(:status, 'completed')

      patch :complete, params: { cart_id: order.prefixed_id, id: payment_session.to_param, external_data: { agent_instrument: agent_instrument } }

      expect(response).to have_http_status(:ok)
      expect(json_response['status']).to eq('completed')
    end
  end

  describe 'GET #show' do
    it 'returns a payment session' do
      get :show, params: { cart_id: order.prefixed_id, id: payment_session.to_param }

      expect(response).to have_http_status(:ok)
      expect(json_response['id']).to eq(payment_session.prefixed_id)
      expect(json_response['status']).to eq('pending')
      expect(json_response['amount']).to eq(Spree::Money::Rounding.format(payment_session.amount, payment_session.currency))
      expect(json_response['external_data']).to eq({ 'client_secret' => 'secret_123' })
    end

    it 'finds payment session by external_id' do
      get :show, params: { cart_id: order.prefixed_id, id: payment_session.external_id }

      expect(response).to have_http_status(:ok)
      expect(json_response['id']).to eq(payment_session.prefixed_id)
    end

    context 'error handling' do
      it 'returns not found for non-existent payment session' do
        get :show, params: { cart_id: order.prefixed_id, id: 'ps_invalid' }

        expect(response).to have_http_status(:not_found)
      end

      it 'returns not found for payment session from another order' do
        other_user = spree_customers(:jane)
        other_order = spree_carts(:other_filled).tap { |cart| cart.update!(customer: other_user) }
        other_session = Spree::PaymentSessions::Bogus.create!(
          cart: other_order, payment_method: payment_method, external_id: 'bogus_2', status: 'pending',
          currency: 'USD', amount: other_order.total
        )

        get :show, params: { cart_id: order.prefixed_id, id: other_session.to_param }

        expect(response).to have_http_status(:not_found)
      end

      it 'returns not found for external_id from another order' do
        other_user = spree_customers(:jane)
        other_order = spree_carts(:other_filled).tap { |cart| cart.update!(customer: other_user) }
        other_session = Spree::PaymentSessions::Bogus.create!(
          cart: other_order, payment_method: payment_method, external_id: 'bogus_2', status: 'pending',
          currency: 'USD', amount: other_order.total
        )

        get :show, params: { cart_id: order.prefixed_id, id: other_session.external_id }

        expect(response).to have_http_status(:not_found)
      end
    end
  end

  describe 'PATCH #update' do
    it 'updates the payment session' do
      patch :update, params: { cart_id: order.prefixed_id, id: payment_session.to_param, amount: '50.00' }

      expect(response).to have_http_status(:ok)
      expect(json_response['id']).to eq(payment_session.prefixed_id)
      expect(json_response['amount']).to eq('50.00')
    end

    it 'rejects the update once a rule excludes the method from the cart' do
      Spree::PaymentMethodRules::CompanyRule.create!(payment_method: payment_method)

      patch :update, params: { cart_id: order.prefixed_id, id: payment_session.to_param, amount: '50.00' }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('payment_method_unavailable')
      expect(payment_session.reload.amount).to eq(order.total)
    end

    # Every gateway's provider-side payment is in the currency the session opened in.
    it 'refuses the update once the cart has changed currency' do
      payment_session.update_columns(currency: 'JPY')

      patch :update, params: { cart_id: order.prefixed_id, id: payment_session.to_param, amount: '50.00' }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('currency_changed')
      expect(payment_session.reload.amount).to eq(order.total)
    end

    # A storefront can still hold the id of a session that was replaced or
    # retired; its provider-side payment can no longer change. (A settled
    # session is refused earlier, by the cart's completion claim.)
    %w[canceled expired].each do |status|
      it "refuses a #{status} session without asking the gateway" do
        payment_session.update_columns(status: status)

        patch :update, params: { cart_id: order.prefixed_id, id: payment_session.to_param, amount: '50.00' }

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('payment_session_closed')
        # The bogus gateway would have moved the amount had it been asked.
        expect(payment_session.reload.amount).to eq(order.total)
        expect(payment_session.status).to eq(status)
      end
    end

    it 'refuses a pending session past its expiry' do
      payment_session.update_columns(expires_at: 1.minute.ago)

      patch :update, params: { cart_id: order.prefixed_id, id: payment_session.to_param, amount: '50.00' }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('payment_session_closed')
      expect(payment_session.reload.amount).to eq(order.total)
    end

    # A refusal leaves the action early; the cart has not changed, so its
    # version must not move either.
    it 'leaves the cart lock_version unchanged when it refuses the update' do
      payment_session.update_columns(status: 'canceled')

      expect do
        patch :update, params: { cart_id: order.prefixed_id, id: payment_session.to_param, amount: '50.00' }
      end.not_to(change { order.reload.lock_version })
      expect(response).to have_http_status(:unprocessable_content)
    end

    # A declined confirm can leave the provider's payment open for another try.
    it 'updates a failed session' do
      payment_session.update_columns(status: 'failed')

      patch :update, params: { cart_id: order.prefixed_id, id: payment_session.to_param, amount: '50.00' }

      expect(response).to have_http_status(:ok)
      expect(json_response['amount']).to eq('50.00')
    end

    it 'answers payment_session_closed when the gateway finds the payment already retired' do
      gateway = Spree::PaymentMethod.find(payment_method.id)
      allow(gateway).to receive(:update_payment_session) do |payment_session:, **|
        payment_session.cancel
        payment_session.errors.add(:base, :closed, message: 'gone')
        payment_session
      end
      allow_any_instance_of(Spree::PaymentSession).to receive(:payment_method).and_return(gateway)

      # The session was closed here, so the cart's version moves with it.
      expect do
        patch :update, params: { cart_id: order.prefixed_id, id: payment_session.to_param, amount: '50.00' }
      end.to change { order.reload.lock_version }.by(1)

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('payment_session_closed')
      expect(payment_session.reload).to be_canceled
    end

    it 'refuses the update once the buyer has left the company the cart names' do
      company = Spree::Company.create!(name: 'Acme Corp 2', store: store)
      membership = Spree::CompanyMembership.create!(company: company, customer: user)
      order.update!(company: company)
      membership.destroy!

      patch :update, params: { cart_id: order.prefixed_id, id: payment_session.to_param, amount: '50.00' }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('company_unavailable')
      expect(payment_session.reload.amount).to eq(order.total)
    end

    context 'when the cart is already completed' do
      before { order.update_columns(completed_at: Time.current) }

      it 'returns not found' do
        patch :update, params: { cart_id: order.prefixed_id, id: payment_session.to_param, amount: '50.00' }

        expect(response).to have_http_status(:not_found)
      end
    end
  end

  describe 'PATCH #complete' do
    # A session opened before the membership ended must not take the money
    # for a cart checkout will refuse.
    it 'refuses a pending session once the buyer has left the company the cart names' do
      company = Spree::Company.create!(name: 'Acme Corp 3', store: store)
      membership = Spree::CompanyMembership.create!(company: company, customer: user)
      order.update!(company: company)
      membership.destroy!
      expect(Spree.payment_session_complete_workflow).not_to receive(:call)

      patch :complete, params: { cart_id: order.prefixed_id, id: payment_session.to_param }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('company_unavailable')
      expect(payment_session.reload).to be_pending
    end

    it 'refuses a pending session of a buyer without a company on a channel that sells to companies only' do
      order.channel.update!(preferred_storefront_access: 'company_required')
      expect(Spree.payment_session_complete_workflow).not_to receive(:call)

      patch :complete, params: { cart_id: order.prefixed_id, id: payment_session.to_param }

      expect(json_response['error']['code']).to eq('company_activation_required')
      expect(payment_session.reload).to be_pending
    end

    it 'completes the payment session' do
      patch :complete, params: { cart_id: order.prefixed_id, id: payment_session.to_param, session_result: 'success' }

      expect(response).to have_http_status(:ok)
      expect(json_response['status']).to eq('completed')
    end

    it 'completes the payment session by external_id' do
      patch :complete, params: { cart_id: order.prefixed_id, id: payment_session.external_id, session_result: 'success' }

      expect(response).to have_http_status(:ok)
      expect(json_response['status']).to eq('completed')
      expect(json_response['id']).to eq(payment_session.prefixed_id)
    end

    # The cart changed currency after the session opened, so what the session
    # took is in a currency the cart no longer charges in.
    it 'returns a payment taken in another currency than the cart\'s instead of counting it' do
      payment_session.update_columns(currency: 'JPY')
      # Settles as a provider gateway does once the buyer has paid.
      allow_any_instance_of(Spree::PaymentSessions::Bogus).to receive(:complete).and_wrap_original do |original|
        original.receiver.settle_payment!(captured: true)
        original.call
      end

      patch :complete, params: { cart_id: order.prefixed_id, id: payment_session.to_param, session_result: 'success' }

      expect(response).to have_http_status(:unprocessable_content)
      # Staff refund it by hand, so it is not on its way back yet.
      expect(json_response['error']).to include(
        'code' => 'processing_error', 'message' => I18n.t('spree.payment_return_pending'), 'details' => { 'code' => 'payment_return_pending' }
      )
      payment = payment_session.reload.own_payment
      expect(payment).to be_unapplied
      expect(order.reload.payments.valid.reject(&:unapplied?)).to be_empty
      expect(Spree::Checkout::Requirements.new(order).call(completion: true).pluck(:code)).to include('payment_required')
    end

    context 'when session is already completed' do
      before do
        payment_session.update_column(:status, 'completed')
      end

      it 'returns success without re-processing' do
        patch :complete, params: { cart_id: order.prefixed_id, id: payment_session.to_param, session_result: 'success' }

        expect(response).to have_http_status(:ok)
        expect(json_response['status']).to eq('completed')
      end

      it 'still resolves when a webhook already completed the cart' do
        order.update_columns(completed_at: Time.current)

        patch :complete, params: { cart_id: order.prefixed_id, id: payment_session.to_param, session_result: 'success' }

        expect(response).to have_http_status(:ok)
        expect(json_response['status']).to eq('completed')
      end
    end
  end
end
