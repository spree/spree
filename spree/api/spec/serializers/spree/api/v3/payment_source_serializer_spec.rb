require 'spec_helper'

RSpec.describe Spree::Api::V3::PaymentSourceSerializer do
  let(:store) { @default_store }
  let(:payment_method) { Spree::Gateway::CustomPaymentSourceMethod.create!(name: 'Custom 1') }
  let(:payment_source) do
    Spree::PaymentSource.create!(payment_method: payment_method, gateway_payment_profile_id: 'pp_abc123')
  end
  let(:base_params) { { store: store, currency: store.default_currency } }

  subject { described_class.new(payment_source, params: base_params).to_h }

  it 'includes expected attributes' do
    expect(subject.keys).to match_array(%w[id gateway_payment_profile_id type display_name])
  end

  it 'names a plain source by the family' do
    expect(subject['type']).to eq('payment_source')
  end

  it 'gives the name of the kind for people' do
    expect(subject['display_name']).to eq('Payment Source')

    named = Class.new(Spree::PaymentSource) { def self.display_name = 'iDEAL' }
    stub_const('Spree::PaymentSources::Ideal', named)
    source = Spree::PaymentSources::Ideal.new(payment_method: payment_method)

    expect(described_class.new(source, params: base_params).to_h).to include('type' => 'ideal', 'display_name' => 'iDEAL')
  end

  it "names a provider's source by its short name, never its class" do
    payment_source.update_column(:type, 'SpreeStripe::PaymentSources::AfterPay')

    expect(subject['type']).to eq('after_pay')
  end

  it 'names a source without a class as its payment provider names it' do
    payment_source.update!(provider_kind: 'eps')

    expect(subject).to include('type' => 'eps', 'display_name' => 'Eps')
  end

  it 'returns the prefixed id' do
    expect(subject['id']).to eq(payment_source.prefixed_id)
  end

  it 'exposes gateway_payment_profile_id for saved payment method flows' do
    expect(subject['gateway_payment_profile_id']).to eq('pp_abc123')
  end

  it 'does not expose metadata in Store API responses' do
    payment_source.update!(metadata: { 'email' => 'user@example.com' })
    expect(subject).not_to have_key('metadata')
  end
end
