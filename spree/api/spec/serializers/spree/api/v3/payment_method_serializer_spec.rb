require 'spec_helper'

RSpec.describe Spree::Api::V3::PaymentMethodSerializer do
  let(:store) { @default_store }

  subject(:payload) { described_class.new(payment_method, params: { store: store, currency: 'USD' }).to_h }

  context 'with a provider that declares public preferences' do
    let(:payment_method) do
      Spree::Gateway::Bogus.create!(name: 'Credit Card 1', store: store).tap do |method|
        method.set_preference(:dummy_key, 'pk_test_storefront')
        method.set_preference(:dummy_secret_key, 'sk_test_secret')
        method.save!
      end
    end

    it 'sends only those, so the storefront can load the right account' do
      expect(payload['public_preferences'].stringify_keys).to eq('dummy_key' => 'pk_test_storefront')
      expect(payload.to_json).not_to include('sk_test_secret')
    end
  end

  context 'with a provider that declares none' do
    let(:payment_method) { Spree::PaymentMethod::Check.create!(name: 'Check 1', store: store) }

    it 'sends an empty object' do
      expect(payload['public_preferences']).to eq({})
    end
  end

  describe 'agent_payment_handlers' do
    let(:payment_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 1', store: store) }
    let(:handler) do
      Spree::AgentPayments::Handler.new(
        name: 'com.example.payments', id: Spree::AgentPayments::Handler.id_for('example', payment_method), version: '2026-08-25',
        spec: 'https://example.com/spec', schema: 'https://example.com/schema.json', config: { 'profile' => 'prof_1' },
        instruments: [{ 'type' => 'card' }]
      )
    end

    before { allow(payment_method).to receive(:agent_payment_handlers).and_return([handler]) }

    it 'lists none until the merchant turns agent payments on' do
      expect(payload['agent_payment_handlers']).to eq([])
    end

    it 'lists what the method offers once it is on' do
      payment_method.update!(agent_payments_enabled: true)

      expect(payload['agent_payment_handlers']).to eq(
        [{ 'name' => 'com.example.payments', 'id' => "example_#{payment_method.prefixed_id}", 'version' => '2026-08-25',
           'spec' => 'https://example.com/spec', 'schema' => 'https://example.com/schema.json',
           'config' => { 'profile' => 'prof_1' }, 'instruments' => [{ 'type' => 'card' }] }]
      )
    end
  end
end
