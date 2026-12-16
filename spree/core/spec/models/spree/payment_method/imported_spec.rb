require 'spec_helper'

RSpec.describe Spree::PaymentMethod::Imported do
  let(:store) { @default_store }
  let(:payment_method) { described_class.for_store(store) }

  it 'is created once per store' do
    expect(described_class.for_store(store)).to eq(payment_method)
    expect(payment_method.store).to eq(store)
  end

  it 'is never offered at checkout or listed with the store methods' do
    expect(payment_method.available_for_order?(create(:cart, store: store))).to be(false)
    expect(payment_method.storefront_visible).to be(false)
    expect(store.payment_methods.listed).not_to include(payment_method)
  end

  it 'needs no source and never captures an old authorization' do
    payment = build(:payment, payment_method: payment_method, status: 'pending')

    expect(payment_method.source_required?).to be(false)
    expect(payment.can_capture?).to be(false)
    expect(payment_method.capture_on_dispatch?).to be(false)
  end
end

RSpec.describe Spree::Payment, '#record_only?' do
  let(:store) { @default_store }
  let(:variant) { create(:variant, sku: 'RECORD-1') }
  let(:order) { create_imported_order(variant: variant, store: store) }
  let(:card_method) { create(:credit_card_payment_method, store: store) }

  it 'holds for a payment on the Imported method' do
    expect(order.payments.sole).to be_record_only
  end

  it 'holds for an imported order payment with no provider reference' do
    payment = order.payments.sole
    payment.update_columns(payment_method_id: card_method.id, response_code: nil)

    expect(payment.reload).to be_record_only
  end

  it 'does not hold for a payment staff add to an imported order later' do
    unpaid = create_imported_order(variant: variant, store: store, order: { payment_status: 'none' })
    payment = create(:payment, order: unpaid, payment_method: card_method, response_code: nil, amount: 1)

    expect(payment).not_to be_record_only
  end

  it 'does not hold for an ordinary order' do
    expect(create(:payment, payment_method: card_method)).not_to be_record_only
  end

  it 'never sends a refund of a record-only payment to the provider' do
    payment = order.payments.sole
    payment.update_columns(payment_method_id: card_method.id, response_code: nil)
    expect_any_instance_of(card_method.class).not_to receive(:credit)

    expect(Spree.refund_create_workflow.call(payment: payment.reload, amount: 5)).to be_success
  end
end
