require 'spec_helper'

RSpec.describe SpreeStripe::SettleAgentPaymentJob, type: :job do
  use_record_fixtures

  let(:gateway) do
    SpreeStripe::Gateway.create!(name: 'Stripe', store: @default_store,
                                 preferences: { publishable_key: 'pk_test_1', secret_key: 'sk_test_1' })
  end
  let(:cart) { spree_carts(:filled) }
  let!(:payment_session) do
    Spree::PaymentSessions::Stripe.create!(cart: cart, payment_method: gateway, amount: cart.total, currency: cart.currency,
                                           external_id: 'pi_1', status: 'processing')
  end

  def stripe_answers(status)
    allow(Stripe::PaymentIntent).to receive(:retrieve).and_return(
      Stripe::PaymentIntent.construct_from(id: 'pi_1', status: status, metadata: { spree_agent_payment: gateway.prefixed_id })
    )
  end

  it 'frees the cart of a charge Stripe never took' do
    stripe_answers('requires_payment_method')

    expect { described_class.new.perform(payment_session.id) }.to change { cart.completion_claimed? }.from(true).to(false)
    expect(payment_session.reload).to be_failed
  end

  it 'keeps the cart held and asks again while Stripe cannot be reached' do
    allow(Stripe::PaymentIntent).to receive(:retrieve).and_raise(Stripe::APIConnectionError, 'timed out')

    expect { described_class.perform_now(payment_session.id) }.to have_enqueued_job(described_class)
    expect(cart).to be_completion_claimed
  end

  it 'asks again while Stripe is still processing the payment' do
    stripe_answers('processing')

    expect { described_class.perform_now(payment_session.id) }.to have_enqueued_job(described_class)
    expect(payment_session.reload).to be_processing
  end

  context 'when the payment is more than the cart owes' do
    before do
      stripe_answers('succeeded')
      payment_session.update_columns(amount: cart.total + 10)
    end

    it 'returns it again when the first refund failed' do
      allow(Stripe::Refund).to receive(:create).and_raise(Stripe::APIConnectionError, 'timed out')
      expect { described_class.perform_now(payment_session.id) }.to have_enqueued_job(described_class)
      expect(payment_session.reload).to be_completed

      allow(Stripe::Refund).to receive(:create).and_return(Stripe::Refund.construct_from(id: 're_1', status: 'succeeded'))
      expect { described_class.perform_now(payment_session.id) }.not_to have_enqueued_job(described_class)
      expect(payment_session.reload).to be_canceled
    end
  end

  it 'tells staff which payment to look up when Stripe never answers' do
    allow(Stripe::PaymentIntent).to receive(:retrieve).and_raise(Stripe::AuthenticationError, 'Invalid API Key provided')
    allow(Rails.error).to receive(:report)
    job = described_class.new(payment_session.id)
    job.exception_executions = { '[StandardError]' => 9 }

    expect { job.perform_now }.to raise_error(Stripe::AuthenticationError)
    expect(Rails.error).to have_received(:report).with(
      Stripe::AuthenticationError,
      hash_including(handled: false, context: { payment_session_id: payment_session.id, cart_id: cart.id, payment_intent_id: 'pi_1' })
    )
  end

  it 'looks again for a session its request has not saved yet, then leaves it to the webhook' do
    expect { described_class.perform_now(0) }.to have_enqueued_job(described_class).with(0)

    job = described_class.new(0)
    job.exception_executions = { '[SpreeStripe::SettleAgentPaymentJob::SessionNotSaved]' => 4 }
    expect { job.perform_now }.not_to have_enqueued_job(described_class)
  end

  it 'does nothing once the outcome is known' do
    payment_session.fail
    allow(Stripe::PaymentIntent).to receive(:retrieve)

    described_class.new.perform(payment_session.id)

    expect(Stripe::PaymentIntent).not_to have_received(:retrieve)
  end
end
