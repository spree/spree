require 'spec_helper'

RSpec.describe Spree::Api::V3::CreditCardSerializer do
  use_record_fixtures

  let(:store) { @default_store }
  let(:credit_card) do
    Spree::CreditCard.create!(
      payment_method: spree_payment_methods(:credit_card),
      number: '4111111111111111',
      verification_value: 123,
      cc_type: 'visa',
      month: 12,
      year: 1.year.from_now.year,
      name: 'John Doe',
      default: true,
      gateway_payment_profile_id: 'pm_abc123'
    )
  end
  let(:base_params) { { store: store, currency: store.default_currency } }

  subject { described_class.new(credit_card, params: base_params).to_h }

  it 'includes all expected attributes' do
    expect(subject.keys).to match_array(%w[
      id brand last4 month year name default gateway_payment_profile_id payment_method_id wallet_type
    ])
  end

  it 'names the wallet a card was paid through' do
    expect(subject['wallet_type']).to be_nil

    credit_card.update!(metadata: { 'wallet' => { 'type' => 'apple_pay' } })
    expect(described_class.new(credit_card, params: base_params).to_h['wallet_type']).to eq('apple_pay')
  end

  it 'returns the prefixed id' do
    expect(subject['id']).to eq(credit_card.prefixed_id)
  end

  it 'returns correct attribute values' do
    expect(subject['brand']).to eq('visa')
    expect(subject['last4']).to eq('1111')
    expect(subject['month']).to eq(12)
    expect(subject['year']).to eq(1.year.from_now.year)
    expect(subject['name']).to eq('John Doe')
    expect(subject['default']).to be true
  end

  # A storefront offers a saved card only for the payment method that saved it.
  it 'names the payment method the card was saved with' do
    expect(subject['payment_method_id']).to eq(credit_card.payment_method.prefixed_id)
  end

  it 'exposes gateway_payment_profile_id for saved card flows' do
    expect(subject['gateway_payment_profile_id']).to eq('pm_abc123')
  end

  context 'without name' do
    let(:credit_card) do
      card = Spree::CreditCard.new(
        payment_method: spree_payment_methods(:credit_card),
        number: '4111111111111111',
        month: 12,
        year: 1.year.from_now.year,
        verification_value: 123,
        cc_type: 'visa',
        name: nil
      )
      card.save(validate: false)
      card
    end

    it 'returns nil for name' do
      expect(subject['name']).to be_nil
    end
  end
end
