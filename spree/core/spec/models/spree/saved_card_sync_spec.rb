require 'spec_helper'

RSpec.describe Spree::SavedCardSync, type: :model do
  let(:store) { @default_store }
  let(:payment_method) { create(:credit_card_payment_method, store: store) }

  it 'refuses a payment method that cannot link saved cards' do
    sync = build(:saved_card_sync, store: store, payment_method: create(:check_payment_method, store: store))

    expect(sync).not_to be_valid
    expect(sync.errors[:payment_method]).to be_present
  end

  it 'refuses a second run while one is active on the same payment method' do
    create(:saved_card_sync, store: store, payment_method: payment_method)

    second = build(:saved_card_sync, store: store, payment_method: payment_method)
    expect(second).not_to be_valid
    expect(second.errors[:base]).to be_present

    described_class.update_all(status: 'completed')
    expect(second).to be_valid
  end

  it 'enqueues the linking job' do
    sync = create(:saved_card_sync, store: store, payment_method: payment_method)

    expect { sync.enqueue }.to have_enqueued_job(Spree::PaymentMethods::LinkSavedCardsJob).with(sync.id)
  end
end
