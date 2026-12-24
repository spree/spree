require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Orders::PaymentsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:order_with_payment) { spree_orders(:ready_to_ship) }
  let!(:payment) { order_with_payment.payments.first }

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    # Each saved-card payment answers can_authorize and can_capture from its
    # capture events and its checkout session.
    it_behaves_like 'a list without N+1 queries' do
      let(:customer) { spree_customers(:jane) }
      let(:unpaid_order) { spree_orders(:placed).tap { |order| order.update!(customer: customer) } }

      before do
        gateway = Spree::Gateway::Bogus.create!(name: 'Credit Card 1')
        2.times do
          card = Spree::CreditCard.create!(
            name: 'Spree Commerce',
            number: '4111111111111111',
            month: 12,
            year: 1.year.from_now.year,
            verification_value: 123,
            cc_type: 'visa',
            customer: customer,
            payment_method: gateway,
            gateway_customer_profile_id: "BGS-#{SecureRandom.hex(3)}"
          )
          failed = Spree::Payment.create!(
            order: unpaid_order,
            payment_method: gateway,
            source: card,
            amount: 1,
            status: 'failed',
            response_code: nil
          )
          Spree::PaymentCaptureEvent.create!(payment: failed, amount: 10, status: 'failed')
        end
      end

      subject { get :index, params: { order_id: unpaid_order.prefixed_id }, as: :json }
    end

    it 'returns payments for the order' do
      get :index, params: { order_id: order_with_payment.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data']).to be_an(Array)
      expect(json_response['data'].length).to be >= 1
    end

    it "filters by the payment method's type short name" do
      api_type = payment.payment_method.class.api_type

      get :index, params: { order_id: order_with_payment.prefixed_id, q: { payment_method_type_eq: api_type } }, as: :json
      expect(json_response['data'].pluck('id')).to include(payment.prefixed_id)

      get :index, params: { order_id: order_with_payment.prefixed_id, q: { payment_method_type_eq: 'store_credit' } }, as: :json
      expect(json_response['data'].pluck('id')).not_to include(payment.prefixed_id)
    end

    it 'filters by why a payment failed' do
      declined = Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-2',
        order: order_with_payment,
        amount: 0,
        status: 'failed',
        failure_kind: 'declined'
      )
      Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-3',
        order: order_with_payment,
        amount: 0,
        status: 'failed',
        failure_kind: 'source_invalid'
      )

      get :index, params: { order_id: order_with_payment.prefixed_id, q: { failure_kind_eq: 'declined' } }, as: :json

      expect(json_response['data'].pluck('id')).to eq([declined.prefixed_id])
    end
  end

  describe 'GET #show' do
    it 'returns the payment' do
      get :show, params: { order_id: order_with_payment.prefixed_id, id: payment.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['id']).to eq(payment.prefixed_id)
      expect(json_response['status']).to be_present
    end

    it "returns the payment's page at the gateway dashboard" do
      allow_any_instance_of(Spree::Payment).to receive(:gateway_dashboard_payment_url).and_return('https://dashboard.example.com/payments/ch_123')

      get :show, params: { order_id: order_with_payment.prefixed_id, id: payment.prefixed_id }, as: :json

      expect(json_response['gateway_dashboard_payment_url']).to eq('https://dashboard.example.com/payments/ch_123')
    end

    it 'returns each capture of the payment when expanded' do
      capture = Spree::PaymentCaptureEvent.create!(payment: payment, amount: BigDecimal('25.5'))

      get :show, params: { order_id: order_with_payment.prefixed_id, id: payment.prefixed_id, expand: 'capture_events' }, as: :json

      expect(json_response['capture_events']).to include(include('id' => capture.prefixed_id, 'amount' => '25.50'))
    end

    it 'reports which card checks failed' do
      payment.update_columns(avs_response: 'Y', cvv_response_code: 'N', cvv_response_message: 'CVV does not match')

      get :show, params: { order_id: order_with_payment.prefixed_id, id: payment.prefixed_id }, as: :json

      expect(json_response).to include('avs_risky' => false, 'cvv_risky' => true)
    end

    it 'says why the payment failed' do
      payment.update_columns(status: 'failed', failure_kind: 'action_required')

      get :show, params: { order_id: order_with_payment.prefixed_id, id: payment.prefixed_id }, as: :json

      expect(json_response['failure_kind']).to eq('action_required')
    end

    it 'reports whether the payment method allows voiding and capturing' do
      allow_any_instance_of(payment.payment_method.class).to receive(:can_void?).and_return(false)
      allow_any_instance_of(payment.payment_method.class).to receive(:can_capture?).and_return(false)
      payment.update_columns(status: 'checkout')

      get :show, params: { order_id: order_with_payment.prefixed_id, id: payment.prefixed_id }, as: :json

      expect(json_response).to include('can_void' => false, 'can_capture' => false)
    end

    it 'reports true when the payment method allows voiding and capturing' do
      allow_any_instance_of(payment.payment_method.class).to receive(:can_void?).and_return(true)
      allow_any_instance_of(payment.payment_method.class).to receive(:can_capture?).and_return(true)
      payment.update_columns(status: 'checkout')

      get :show, params: { order_id: order_with_payment.prefixed_id, id: payment.prefixed_id }, as: :json

      expect(json_response).to include('can_void' => true, 'can_capture' => true)
    end

    it 'returns 404 for unknown payment id' do
      get :show, params: { order_id: order_with_payment.prefixed_id, id: 'pay_unknown' }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'POST #create' do
    let(:order) { spree_orders(:placed) }
    let(:payment_method) { Spree::PaymentMethod::Check.create!(name: 'Check 1') }

    it 'creates a payment' do
      post :create, params: {
        order_id: order.prefixed_id,
        payment_method_id: payment_method.prefixed_id,
        amount: order.total
      }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['status']).to be_present
    end

    context 'as a staffer with the Order manager permissions' do
      let(:staffer) do
        permissions = %w[write_orders write_payments write_fulfillments write_refunds write_gift_cards
                         write_store_credits read_customers read_products]
        Spree.admin_user_class.create!(email: 'staffer@example.com', password: 'secret123').tap do |user|
          Spree::RoleUser.create!(
            user: user,
            role: Spree::Role.create!(name: 'order manager', permissions: permissions, resource: store)
          )
        end
      end
      let(:headers) do
        { 'Authorization' => "Bearer #{Spree::Api::V3::TestingSupport.generate_jwt(staffer, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_ADMIN)}" }
      end

      before { request.headers['X-Spree-Api-Key'] = nil }

      it 'creates a payment' do
        post :create, params: {
          order_id: order.prefixed_id,
          payment_method_id: payment_method.prefixed_id,
          amount: order.total
        }, as: :json

        expect(response).to have_http_status(:created)
        expect(order.reload.payments.pluck(:payment_method_id)).to eq([payment_method.id])
      end
    end

    it 'returns 404 for unknown payment_method prefixed id' do
      post :create, params: {
        order_id: order.prefixed_id,
        payment_method_id: 'pm_unknown',
        amount: order.total
      }, as: :json

      expect(response).to have_http_status(:not_found)
    end

    context 'when payment_method belongs to a different store' do
      let(:other_store) { spree_stores(:other) }
      let(:other_store_payment_method) do
        Spree::PaymentMethod::Check.create!(name: 'Check 2', store: other_store)
      end

      it 'returns 404 and does not attach the cross-store method' do
        post :create, params: {
          order_id: order.prefixed_id,
          payment_method_id: other_store_payment_method.prefixed_id,
          amount: order.total
        }, as: :json

        expect(response).to have_http_status(:not_found)
        expect(order.reload.payments.count).to eq(0)
      end
    end

    context 'when payment_method does not require a source' do
      it 'ignores source_id silently' do
        post :create, params: {
          order_id: order.prefixed_id,
          payment_method_id: payment_method.prefixed_id,
          source_id: 'card_doesnt_matter',
          amount: order.total
        }, as: :json

        expect(response).to have_http_status(:created)
        payment = order.payments.find_by_prefix_id(json_response['id'])
        expect(payment.source).to be_nil
      end
    end

    context 'off-session charge against a saved credit card (source_id)' do
      let(:customer) { spree_customers(:jane) }
      let(:order) { spree_orders(:other_placed).tap { |order| order.update!(customer: customer) } }
      let(:credit_card_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 2') }
      let(:saved_card) do
        Spree::CreditCard.create!(
          name: 'Spree Commerce',
          number: '4111111111111111',
          month: 12,
          year: 1.year.from_now.year,
          verification_value: 123,
          cc_type: 'visa',
          customer: customer,
          payment_method: credit_card_method
        )
      end

      it 'attaches the saved card' do
        post :create, params: {
          order_id: order.prefixed_id,
          payment_method_id: credit_card_method.prefixed_id,
          source_id: saved_card.prefixed_id,
          amount: order.total
        }, as: :json

        expect(response).to have_http_status(:created)
        payment = order.payments.find_by_prefix_id(json_response['id'])
        expect(payment.source).to eq(saved_card)
        expect(payment.payment_method).to eq(credit_card_method)
      end

      context 'when source belongs to a different customer' do
        let(:other_customer) { spree_customers(:sam) }
        let(:other_card) do
          Spree::CreditCard.create!(
            name: 'Spree Commerce',
            number: '4111111111111111',
            month: 12,
            year: 1.year.from_now.year,
            verification_value: 123,
            cc_type: 'visa',
            customer: other_customer,
            payment_method: credit_card_method
          )
        end

        it 'returns 404 to prevent cross-customer use' do
          post :create, params: {
            order_id: order.prefixed_id,
            payment_method_id: credit_card_method.prefixed_id,
            source_id: other_card.prefixed_id,
            amount: order.total
          }, as: :json

          expect(response).to have_http_status(:not_found)
          expect(order.reload.payments.count).to eq(0)
        end
      end

      context 'when the card was saved through another payment method' do
        let(:other_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 3') }
        let(:other_method_card) do
          Spree::CreditCard.create!(
            name: 'Spree Commerce',
            number: '4111111111111111',
            month: 12,
            year: 1.year.from_now.year,
            verification_value: 123,
            cc_type: 'visa',
            customer: customer,
            payment_method: other_method
          )
        end

        it 'returns 404 because this gateway cannot charge it' do
          post :create, params: {
            order_id: order.prefixed_id,
            payment_method_id: credit_card_method.prefixed_id,
            source_id: other_method_card.prefixed_id,
            amount: order.total
          }, as: :json

          expect(response).to have_http_status(:not_found)
          expect(order.reload.payments.count).to eq(0)
        end
      end

      context 'with invalid source prefix id' do
        it 'returns 404' do
          post :create, params: {
            order_id: order.prefixed_id,
            payment_method_id: credit_card_method.prefixed_id,
            source_id: 'card_doesnt_exist',
            amount: order.total
          }, as: :json

          expect(response).to have_http_status(:not_found)
        end
      end

      context 'when the payment method cannot charge a saved source with no buyer present' do
        before { allow_any_instance_of(Spree::Gateway::Bogus).to receive(:unattended_payments_supported?).and_return(false) }

        it 'refuses the saved card and adds no payment' do
          post :create, params: {
            order_id: order.prefixed_id,
            payment_method_id: credit_card_method.prefixed_id,
            source_id: saved_card.prefixed_id,
            amount: order.total
          }, as: :json

          expect(response).to have_http_status(:unprocessable_content)
          expect(json_response['error']['message']).to eq(
            'This payment method cannot charge a saved card. The customer pays with it at checkout.'
          )
          expect(order.reload.payments.count).to eq(0)
        end
      end
    end

    context 'when amount is missing' do
      it 'defaults to the outstanding balance' do
        post :create, params: {
          order_id: order.prefixed_id,
          payment_method_id: payment_method.prefixed_id
        }, as: :json

        expect(response).to have_http_status(:created)
        payment = order.payments.find_by_prefix_id(json_response['id'])
        expect(payment.amount).to eq(order.outstanding_balance)
      end

      it 'defaults to what the payments already recorded leave unpaid' do
        first = Spree::Payment.create!(
          source: spree_credit_cards(:ready_to_ship),
          order: order,
          payment_method: payment_method,
          amount: 40,
          response_code: nil
        )

        post :create, params: { order_id: order.prefixed_id, payment_method_id: payment_method.prefixed_id }, as: :json

        expect(response).to have_http_status(:created)
        payment = order.payments.find_by_prefix_id(json_response['id'])
        expect(payment.amount).to eq(order.total - 40)
        expect(first.reload.status).to eq('checkout')
      end
    end

    context "when the order already has a payment that isn't processed" do
      let!(:first) do
        Spree::Payment.create!(
          source: spree_credit_cards(:ready_to_ship),
          order: order,
          payment_method: payment_method,
          amount: 40,
          response_code: nil
        )
      end

      it 'leaves it live' do
        post :create, params: { order_id: order.prefixed_id, payment_method_id: payment_method.prefixed_id, amount: '10' }, as: :json

        expect(response).to have_http_status(:created)
        expect(first.reload.status).to eq('checkout')
        expect(first.can_capture?).to be(true)
      end
    end

    context 'when the order has nothing left to pay and no amount is given' do
      it 'refuses a zero payment' do
        Spree::Payment.create!(
          source: spree_credit_cards(:ready_to_ship),
          order: order,
          payment_method: payment_method,
          amount: order.total,
          response_code: nil
        )

        post :create, params: { order_id: order.prefixed_id, payment_method_id: payment_method.prefixed_id }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('invalid_money_format')
        expect(order.payments.count).to eq(1)
      end
    end

    context 'when amount is not positive' do
      %w[-100.00 0].each do |amount|
        it "refuses #{amount}" do
          post :create, params: {
            order_id: order.prefixed_id,
            payment_method_id: payment_method.prefixed_id,
            amount: amount
          }, as: :json

          expect(response).to have_http_status(:unprocessable_content)
          expect(json_response['error']['code']).to eq('invalid_money_format')
          expect(order.payments).to be_empty
        end
      end
    end
  end

  describe 'PATCH #capture' do
    before do
      payment.update_column(:status, 'pending') if payment.status != 'pending'
    end

    it 'captures the payment' do
      patch :capture, params: {
        order_id: order_with_payment.prefixed_id,
        id: payment.prefixed_id
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['status']).to eq('completed')
      expect(payment.reload.status).to eq('completed')
    end

    context 'with a partial amount' do
      it 'hands the workflow the exact amount' do
        expect(Spree.payment_capture_workflow).to receive(:call).with(payment: payment, amount: BigDecimal('1.15')).and_call_original

        patch :capture, params: {
          order_id: order_with_payment.prefixed_id,
          id: payment.prefixed_id,
          amount: '1.15'
        }, as: :json
      end

      [1.15, '1,15', '1.155', '-5.00', '0', 'abc'].each do |amount|
        it "refuses #{amount.inspect} with invalid_money_format" do
          expect(Spree.payment_capture_workflow).not_to receive(:call)

          patch :capture, params: {
            order_id: order_with_payment.prefixed_id,
            id: payment.prefixed_id,
            amount: amount
          }, as: :json

          expect(response).to have_http_status(:unprocessable_content)
          expect(json_response['error']['code']).to eq('invalid_money_format')
          expect(json_response['error']['details']).to have_key('amount')
        end
      end
    end

    context 'when the order total came down after the payment was authorized' do
      let!(:order_with_payment) { spree_orders(:draft_pair) }
      let!(:payment) do
        Spree::Payment.create!(
          payment_method: spree_payment_methods(:credit_card),
          source: spree_credit_cards(:ready_to_ship),
          response_code: 'BGS-7',
          order: order_with_payment,
          amount: order_with_payment.total,
          status: 'pending'
        )
      end

      before do
        removed_item = order_with_payment.line_items.last
        Spree.order_remove_line_item_service.call(order: order_with_payment, line_item: removed_item)
        expect(order_with_payment.reload.total).to be < payment.amount
      end

      it 'captures only what the order still owes, and the order reads paid' do
        patch :capture, params: { order_id: order_with_payment.prefixed_id, id: payment.prefixed_id }, as: :json

        expect(response).to have_http_status(:ok)
        expect(BigDecimal(json_response['amount'])).to eq(order_with_payment.total)
        expect(payment.reload.captured_amount).to eq(order_with_payment.total)
        expect(order_with_payment.payments.pending).to be_empty

        Spree::Orders::UpdateStatuses.new.call(order: order_with_payment)
        expect(order_with_payment.reload.payment_status).to eq('paid')
      end

      it 'refuses an amount above what the order still owes, capturing nothing' do
        patch :capture, params: {
          order_id: order_with_payment.prefixed_id, id: payment.prefixed_id, amount: payment.amount.to_s
        }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['message']).to match(/cannot exceed the .+ the order still owes/)
        expect(payment.reload).to be_pending
        expect(payment.captured_amount).to eq(0)
      end
    end

    context 'when payment is already completed' do
      before { payment.update_column(:status, 'completed') }

      it 'is a no-op (an already-done transition is a success)' do
        patch :capture, params: {
          order_id: order_with_payment.prefixed_id,
          id: payment.prefixed_id
        }, as: :json

        expect(response).to have_http_status(:ok)
        expect(payment.reload.status).to eq('completed')
      end
    end

    context 'when the gateway returns a failure' do
      before do
        # Bogus gateway forces a failure when the authorization doesn't start with `BGS-`.
        payment.update_column(:response_code, 'INVALID-AUTH')
      end

      it 'returns 422 with the gateway error message' do
        patch :capture, params: {
          order_id: order_with_payment.prefixed_id,
          id: payment.prefixed_id
        }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['message']).to eq('Bogus Gateway: Forced failure')
        expect(payment.reload.status).to eq('failed')
      end
    end
  end

  describe 'PATCH #authorize' do
    let(:customer) { spree_customers(:jane) }
    let(:order) { spree_orders(:placed).tap { |order| order.update!(customer: customer) } }
    let(:credit_card_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 4') }
    let(:saved_card) do
      Spree::CreditCard.create!(
        name: 'Spree Commerce',
        number: '4111111111111111',
        month: 12,
        year: 1.year.from_now.year,
        verification_value: 123,
        cc_type: 'visa',
        customer: customer,
        payment_method: credit_card_method,
        gateway_customer_profile_id: 'BGS-RETRY'
      )
    end
    let!(:failed_payment) do
      Spree::Payment.create!(
        order: order,
        payment_method: credit_card_method,
        source: saved_card,
        amount: order.total,
        status: 'failed',
        response_code: nil
      )
    end

    def authorize_payment(target = failed_payment)
      patch :authorize, params: { order_id: order.prefixed_id, id: target.prefixed_id }, as: :json
    end

    it 'authorizes a declined saved-card payment again, whatever the capture setting' do
      allow_any_instance_of(Spree::Gateway::Bogus).to receive(:capture_at_checkout?).and_return(true)

      authorize_payment

      expect(response).to have_http_status(:ok)
      expect(json_response['status']).to eq('pending')
      expect(json_response['can_capture']).to be(true)
      expect(json_response['can_authorize']).to be(false)
      expect(failed_payment.reload).to be_pending
      expect(failed_payment.response_code).to be_present
    end

    it 'leaves it failed, with the reason, when the gateway refuses it again' do
      saved_card.update_columns(gateway_customer_profile_id: 'DECLINED')

      authorize_payment

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['message']).to eq('Bogus Gateway: Forced failure')
      expect(failed_payment.reload).to be_failed
    end

    it 'refuses a payment already authorized, without calling the gateway' do
      failed_payment.update_columns(status: 'pending')
      expect_any_instance_of(Spree::Gateway::Bogus).not_to receive(:authorize)

      authorize_payment

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['message']).to eq(
        'Only a payment charged on a saved card and never authorized can be authorized.'
      )
    end

    it 'is not found for a payment of another order' do
      authorize_payment(payment)

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'PATCH #void' do
    it 'voids the payment' do
      patch :void, params: {
        order_id: order_with_payment.prefixed_id,
        id: payment.prefixed_id
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['status']).to eq('void')
      expect(payment.reload.status).to eq('void')
    end

    context 'when payment is already voided' do
      before { payment.update_column(:status, 'void') }

      it 'is a no-op (an already-done transition is a success)' do
        patch :void, params: {
          order_id: order_with_payment.prefixed_id,
          id: payment.prefixed_id
        }, as: :json

        expect(response).to have_http_status(:ok)
        expect(payment.reload.status).to eq('void')
      end
    end

  end
end
