require 'spec_helper'

RSpec.describe Spree::Carts::ReapExpiredJob do
  use_record_fixtures

  let(:store) { @default_store }
  let(:other_store) { spree_stores(:other) }

  after { Spree::Config.store_scope_guard = nil }

  it 'reaps expired carts in the store that owns them' do
    Spree::Config.store_scope_guard = 'raise'
    carts = [store, other_store].map { |owner| Spree::Cart.create!(currency: 'USD', store: owner, updated_at: 1.year.ago) }
    reaped = []
    allow_any_instance_of(Spree::Cart).to receive(:destroy).and_wrap_original do |original|
      reaped << [original.receiver, Spree::Current.store]
      original.call
    end

    described_class.perform_now

    expect(reaped).to contain_exactly([carts.first, store], [carts.last, other_store])
    expect(Spree::Cart.where(id: carts.map(&:id))).to be_empty
  end

  # Its payment is the only record of money staff still have to refund.
  it 'keeps an expired cart while a payment on it awaits a refund by hand' do
    kept = spree_carts(:empty).tap { |cart| cart.update!(updated_at: 1.year.ago) }
    refused = spree_carts(:other_empty).tap { |cart| cart.update!(updated_at: 1.year.ago) }
    reaped = Spree::Cart.create!(currency: 'USD', store: store, updated_at: 1.year.ago)
    pay = lambda do |cart, status|
      Spree::Payment.create!(
        cart: cart,
        status: status,
        amount: 45.75,
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        skip_amount_limit: true,
        metadata: { Spree::Payment::REFUND_BY_HAND => true }
      )
    end
    pay.call(kept, 'invalid')
    [refused, reaped].each do |cart|
      payment = pay.call(cart, 'completed')
      Spree::Refund.create!(
        transaction_id: "refund-#{SecureRandom.hex(3)}",
        reason: Spree::RefundReason.create!(name: "Goodwill #{SecureRandom.hex(3)}"),
        status: 'completed',
        payment: payment,
        amount: payment.amount
      )
      payment.update_columns(status: 'invalid')
    end
    # A refund the provider refused leaves the money where it was.
    Spree::Refund.where(payment: refused.payments).update_all(status: 'failed')

    described_class.perform_now

    expect(Spree::Cart.exists?(kept.id)).to be(true)
    expect(Spree::Cart.exists?(refused.id)).to be(true)
    expect(Spree::Cart.exists?(reaped.id)).to be(false)
  end

  it 'keeps a cart that has not expired' do
    cart = spree_carts(:empty)

    described_class.perform_now

    expect(Spree::Cart.exists?(cart.id)).to be(true)
  end
end
