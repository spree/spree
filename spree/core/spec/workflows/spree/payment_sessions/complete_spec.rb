require 'spec_helper'

RSpec.describe Spree::PaymentSessions::Complete do
  use_record_fixtures

  let(:store) { @default_store }
  let(:order) { spree_orders(:empty).tap { |order| order.update!(total: 50) } }
  let(:payment_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 1', store: store) }
  let(:payment_session) do
    Spree::PaymentSessions::Bogus.create!(
      external_id: 'bogus_1',
      external_data: { 'client_secret' => 'bogus_secret_1' },
      status: 'pending',
      currency: 'USD',
      order: order,
      payment_method: payment_method,
      amount: 50
    )
  end

  before { Spree.hooks.clear! }
  after { Spree.hooks.clear! }

  it 'completes the session through the gateway' do
    result = described_class.call(payment_session: payment_session)

    expect(result).to be_success
    expect(result.value.status).to eq('completed')
  end

  it 'passes the client params through to the gateway' do
    expect(payment_method).to receive(:complete_payment_session).
      with(payment_session: payment_session, params: { 'session_result' => 'ok' })
    allow(payment_session).to receive(:payment_method).and_return(payment_method)

    described_class.call(payment_session: payment_session, params: { 'session_result' => 'ok' })
  end

  it 'is an idempotent success on an already-completed session' do
    payment_session.update_column(:status, 'completed')
    expect_any_instance_of(Spree::PaymentMethod).not_to receive(:complete_payment_session)

    result = described_class.call(payment_session: payment_session)

    expect(result).to be_success
  end

  it 'surfaces a gateway error as a failure result' do
    allow(payment_session).to receive(:payment_method).and_return(payment_method)
    allow(payment_method).to receive(:complete_payment_session).
      and_raise(Spree::Core::GatewayError, 'verification failed')

    result = described_class.call(payment_session: payment_session)

    expect(result).to be_failure
    expect(result.error.value).to eq('verification failed')
  end

  describe 'hooks' do
    it 'lets a validate handler veto settlement before the gateway is called' do
      expect_any_instance_of(Spree::PaymentMethod).not_to receive(:complete_payment_session)
      Spree.hooks.register('payment_sessions.complete.validate') { |flow| flow.reject!('on fraud hold') }

      result = described_class.call(payment_session: payment_session)

      expect(result).to be_failure
      expect(result.error.to_s).to eq('on fraud hold')
      expect(payment_session.reload.status).to eq('pending')
    end

    it 'runs after_complete with the settled session' do
      seen = nil
      Spree.hooks.register('payment_sessions.complete.after_complete') { |flow| seen = flow.payment_session.status }

      described_class.call(payment_session: payment_session)

      expect(seen).to eq('completed')
    end
  end

  # A double charge, settled by the buyer's own tab: the order was
  # already paid through another session.
  context 'when the session paid more than its owner still owes' do
    before do
      allow(Rails.error).to receive(:report)
      Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-1',
        order: order,
        amount: 50,
        status: 'completed'
      )
      allow(payment_session).to receive(:payment_method).and_return(payment_method)
      allow(payment_method).to receive(:complete_payment_session) do |payment_session:, **|
        payment_session.settle_payment!(captured: true)
        payment_session.complete
      end
    end

    it 'returns the payment and tells the buyer to pay again' do
      result = described_class.call(payment_session: payment_session)

      expect(result).to be_failure
      expect(result.error.to_s).to eq(I18n.t('spree.payment_returned'))
      returned = payment_session.own_payment
      expect(returned.status).to eq('invalid')
      expect(returned.refunds.sole.amount).to eq(50)
      expect(payment_session.reload.status).to eq('canceled')
    end

    context 'when the provider refuses the refund' do
      before do
        allow_any_instance_of(Spree::Gateway::Bogus).to receive(:credit).and_raise(Spree::Core::GatewayError, 'Refund declined')
      end

      it 'does not tell the buyer the payment is being returned' do
        result = described_class.call(payment_session: payment_session)

        expect(result).to be_failure
        expect(result.error.to_s).to eq(I18n.t('spree.payment_return_pending'))
        expect(result.error.to_s).to include('We will refund your payment')
        expect(payment_session.own_payment.status).to eq('completed')
        expect(payment_session.reload).to be_completed
      end

      it 'returns it when the confirm is replayed after the provider accepts' do
        described_class.call(payment_session: payment_session)
        allow_any_instance_of(Spree::Gateway::Bogus).to receive(:credit).and_call_original

        result = described_class.call(payment_session: payment_session.reload)

        expect(result.error.to_s).to eq(I18n.t('spree.payment_returned'))
        expect(payment_session.own_payment.status).to eq('invalid')
        expect(payment_session.reload).to be_canceled
      end
    end
  end
end
