require 'spec_helper'

RSpec.describe Spree::Payments::RemoveSavedCardJob, type: :job do
  let(:payment_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 1') }
  let(:card) do
    Spree::CreditCard.create!(
      name: 'Spree Commerce',
      number: '4111111111111111',
      month: 12,
      year: 1.year.from_now.year,
      verification_value: 123,
      cc_type: 'visa',
      payment_method: payment_method,
      gateway_payment_profile_id: 'TOKEN1'
    )
  end

  it 'asks the payment method to remove the card, though it is already removed in Spree' do
    card.destroy
    expect_any_instance_of(payment_method.class).to receive(:remove_payment_source).with(card)

    described_class.perform_now(card.id)
  end

  it 'asks a payment method deleted with its cards to remove them' do
    card
    payment_method.destroy
    expect_any_instance_of(payment_method.class).to receive(:remove_payment_source).with(card)

    described_class.perform_now(card.id)
  end

  it 'asks the payment method to remove a saved source taken off its customer' do
    source = Spree::PaymentSource.create!(payment_method: payment_method, gateway_payment_profile_id: 'SRC1')
    expect_any_instance_of(payment_method.class).to receive(:remove_payment_source).with(source)

    described_class.perform_now(source.id, 'Spree::PaymentSource')
  end

  it 'does nothing for a card that no longer exists' do
    expect { described_class.perform_now(0) }.not_to raise_error
  end
end
