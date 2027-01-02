require 'spec_helper'

RSpec.describe Spree::Api::V3::PaymentSessionSerializer do
  use_record_fixtures

  let(:store) { @default_store }
  let(:order) { spree_orders(:empty) }
  let(:payment_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 1') }
  let(:payment_session) do
    Spree::PaymentSessions::Bogus.create!(
      external_id: 'bogus_1',
      status: 'pending',
      order: order,
      payment_method: payment_method,
      amount: 99.99,
      currency: 'USD',
      external_data: { 'client_secret' => 'secret_123', 'channel' => 'Web' },
      expires_at: 24.hours.from_now,
      customer_external_id: 'cus_abc123'
    )
  end
  let(:base_params) { { store: store, currency: 'USD' } }

  subject { described_class.new(payment_session, params: base_params).to_h }

  describe 'serialized attributes' do
    it 'includes standard attributes' do
      expect(subject).to include(
        'id' => payment_session.prefixed_id,
        'status' => 'pending',
        'amount' => '99.99',
        'currency' => 'USD',
        'customer_external_id' => 'cus_abc123'
      )
    end

    it 'includes external_data' do
      expect(subject['external_data']).to eq({ 'client_secret' => 'secret_123', 'channel' => 'Web' })
    end

    it 'includes prefixed payment_method_id' do
      expect(subject['payment_method_id']).to eq(payment_method.prefixed_id)
    end

    it 'includes prefixed order_id' do
      expect(subject['order_id']).to eq(order.prefixed_id)
    end

    it 'does not include timestamps in Store API' do
      expect(subject).not_to have_key('created_at')
      expect(subject).not_to have_key('updated_at')
    end

    it 'includes expires_at' do
      expect(subject['expires_at']).to be_present
    end
  end
end
