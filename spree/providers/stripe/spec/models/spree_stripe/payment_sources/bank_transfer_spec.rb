require 'spec_helper'

RSpec.describe SpreeStripe::PaymentSources::BankTransfer, type: :model do
  use_record_fixtures

  let(:store) { Spree::Store.default }
  let(:gateway) do
    SpreeStripe::Gateway.create!(
      name: 'Stripe 1',
      preferences: { publishable_key: ENV.fetch('STRIPE_PUBLISHABLE_KEY', 'pk_test_1234567890'),
                     secret_key: ENV.fetch('STRIPE_SECRET_KEY', 'sk_test_1234567890') },
      store: store
    )
  end
  let(:order) { spree_orders(:placed) }
  let(:digital_link) do
    Spree::DigitalLink.create!(
      digital_asset: Spree::DigitalAsset.create!(variant: spree_variants(:shirt), attachment: attachable_fixture('thinking-cat.jpg')),
      line_item: order.line_items.first
    )
  end
  let(:transfer) { described_class.create!(payment_method: gateway) }

  before do
    order.payments.delete_all
    order.update_columns(payment_status: 'authorized')
  end

  it 'holds back a download until the transfer arrives' do
    payment = Spree::Payment.create!(
      response_code: 'BGS-1',
      order: order,
      payment_method: gateway,
      source: transfer,
      amount: order.total,
      status: 'pending'
    )
    expect(digital_link.reload.authorizable?).to be false

    payment.update_columns(status: 'completed')
    order.update_columns(payment_status: 'paid')
    expect(digital_link.reload.authorizable?).to be true
  end
end
