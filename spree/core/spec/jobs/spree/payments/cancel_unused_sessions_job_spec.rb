require 'spec_helper'
require 'active_job/continuation/test_helper'

RSpec.describe Spree::Payments::CancelUnusedSessionsJob, type: :job do
  use_record_fixtures

  let(:store) { @default_store }
  let(:order) { spree_orders(:ready_to_ship) }
  let!(:unused_session) { create_session('bogus_unused') }

  def create_session(external_id)
    Spree::PaymentSessions::Bogus.create!(
      order: order,
      payment_method: spree_payment_methods(:credit_card),
      external_id: external_id,
      amount: order.total,
      currency: order.currency
    )
  end

  it 'cancels the sessions left pending with nothing paid through them' do
    described_class.perform_now(order.id)

    expect(unused_session.reload.status).to eq('canceled')
  end

  it 'asks the provider to cancel a failed session nothing was paid through' do
    unused_session.update_columns(status: 'failed')

    described_class.perform_now(order.id)

    expect(unused_session.reload.status).to eq('canceled')
  end

  it 'leaves a session that settled a payment alone' do
    order.payments.first.update_columns(response_code: unused_session.external_id)

    described_class.perform_now(order.id)

    expect(unused_session.reload.status).to eq('pending')
  end

  it 'reports a refusal and carries on with the other sessions' do
    other_session = create_session('bogus_other')
    allow_any_instance_of(Spree::PaymentSessions::Bogus).to receive(:cancel).and_wrap_original do |method, *arguments|
      raise Spree::Core::GatewayError, 'already paid' if method.receiver.id == unused_session.id

      method.call(*arguments)
    end
    allow(Rails.error).to receive(:report)

    described_class.perform_now(order.id)

    expect(unused_session.reload.status).to eq('pending')
    expect(other_session.reload.status).to eq('canceled')
    expect(Rails.error).to have_received(:report).
      with(an_instance_of(Spree::Core::GatewayError), hash_including(source: 'spree.payments.cancel_unused_sessions'))
  end

  it 'does nothing for an order that no longer exists' do
    expect { described_class.perform_now('nonexistent') }.not_to raise_error
  end

  context 'for a cart whose currency changed' do
    let(:cart) { spree_carts(:filled) }
    let!(:old_currency_session) do
      Spree::PaymentSessions::Bogus.create!(
        payment_method: spree_payment_methods(:credit_card),
        external_id: 'bogus_1',
        external_data: { 'client_secret' => 'bogus_secret_1' },
        status: 'pending',
        currency: 'USD',
        order: cart,
        amount: cart.total
      )
    end
    let!(:current_session) do
      Spree::PaymentSessions::Bogus.create!(
        payment_method: spree_payment_methods(:credit_card),
        external_id: 'bogus_2',
        external_data: { 'client_secret' => 'bogus_secret_2' },
        status: 'pending',
        currency: 'USD',
        order: cart,
        amount: cart.total
      )
    end

    before do
      old_currency_session.update_columns(currency: 'JPY')
    end

    it 'cancels only the sessions opened in another currency' do
      described_class.perform_now(cart_id: cart.id)

      expect(old_currency_session.reload.status).to eq('canceled')
      expect(current_session.reload.status).to eq('pending')
    end

    it 'keeps a session whose currency differs only in case' do
      current_session.update_columns(currency: cart.currency.downcase)

      described_class.perform_now(cart_id: cart.id)

      expect(current_session.reload.status).to eq('pending')
    end
  end

  describe 'interruption and resume' do
    include ActiveJob::Continuation::TestHelper

    around do |example|
      original = ActiveJob::Base.queue_adapter
      ActiveJob::Base.queue_adapter = :test
      example.run
    ensure
      ActiveJob::Base.queue_adapter = original
    end

    it 'asks again about a session the provider could not be reached about' do
      other_session = create_session('bogus_other')
      second_session = [unused_session, other_session].max_by(&:id)
      attempts = 0
      allow_any_instance_of(Spree::PaymentSessions::Bogus).to receive(:cancel).and_wrap_original do |method, *arguments|
        if method.receiver.id == second_session.id
          attempts += 1
          raise Timeout::Error, 'timed out' if attempts == 1
        end

        method.call(*arguments)
      end

      described_class.perform_later(order.id)
      perform_enqueued_jobs

      expect(second_session.reload.status).to eq('pending')

      perform_enqueued_jobs

      expect(attempts).to eq(2)
      expect(second_session.reload.status).to eq('canceled')
    end

    it 'asks again about the first session when the provider could not be reached' do
      attempts = 0
      allow_any_instance_of(Spree::PaymentSessions::Bogus).to receive(:cancel).and_wrap_original do |method, *arguments|
        attempts += 1
        raise Spree::Core::AmbiguousGatewayError, 'connection timed out' if attempts == 1

        method.call(*arguments)
      end
      allow(Rails.error).to receive(:report)

      described_class.perform_later(order.id)
      perform_enqueued_jobs

      expect(unused_session.reload.status).to eq('pending')
      expect(attempts).to eq(1)

      perform_enqueued_jobs(at: 1.hour.from_now)

      expect(attempts).to eq(2)
      expect(unused_session.reload.status).to eq('canceled')
      expect(Rails.error).not_to have_received(:report).
        with(anything, hash_including(source: 'spree.payments.cancel_unused_sessions'))
    end

    it 'does not ask the provider again about a session it already refused' do
      other_session = create_session('bogus_other')
      first_session, second_session = [unused_session, other_session].sort_by(&:id)
      refusals = 0
      allow_any_instance_of(Spree::PaymentSessions::Bogus).to receive(:cancel).and_wrap_original do |method, *arguments|
        next method.call(*arguments) unless method.receiver.id == first_session.id

        refusals += 1
        raise Spree::Core::GatewayError, 'already paid'
      end
      allow(Rails.error).to receive(:report)

      described_class.perform_later(order.id)

      interrupt_job_during_step(described_class, :cancel_sessions, cursor: first_session.id) do
        perform_enqueued_jobs
      end
      perform_enqueued_jobs

      expect(refusals).to eq(1)
      expect(second_session.reload.status).to eq('canceled')
    end
  end
end
