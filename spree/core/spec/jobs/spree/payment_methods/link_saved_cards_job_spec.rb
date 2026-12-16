require 'spec_helper'

RSpec.describe Spree::PaymentMethods::LinkSavedCardsJob, type: :job do
  let(:store) { @default_store }
  let(:payment_method) { create(:credit_card_payment_method, store: store) }
  let(:sync) { create(:saved_card_sync, store: store, payment_method: payment_method) }

  it 'links the cards and reports the counts' do
    customer = create(:customer, password: nil, password_confirmation: nil)

    described_class.perform_now(sync.id)

    sync.reload
    expect(sync).to be_completed
    expect(sync.started_at).to be_present
    expect(sync.completed_at).to be_present
    expect(sync.matched_customers_count).to eq(Spree.customer_class.where.not(email: [nil, '']).count)
    expect(sync.linked_cards_count).to eq(sync.matched_customers_count)
    expect(sync.cursor).to eq("BGS-CUS-#{Spree.customer_class.maximum(:id)}")
    expect(customer.credit_cards.sole).to have_attributes(payment_method: payment_method, last_digits: '1111')
  end

  it 'resumes after the cursor, keeping the counts of earlier executions' do
    first = create(:customer, password: nil, password_confirmation: nil)
    second = create(:customer, password: nil, password_confirmation: nil)
    sync.update_columns(cursor: "BGS-CUS-#{first.id}", matched_customers_count: 1, linked_cards_count: 1)

    described_class.perform_now(sync.id)

    expect(first.credit_cards).to be_empty
    expect(second.credit_cards.count).to eq(1)
    expect(sync.reload.linked_cards_count).to eq(2)
  end

  it "records the provider's error and fails the sync" do
    allow(Spree::SavedCardSync).to receive(:find_by).with(id: sync.id).and_return(sync)
    allow(sync.payment_method).to receive(:link_saved_cards).and_raise(Spree::Core::GatewayError, 'Invalid API key')

    described_class.perform_now(sync.id)

    expect(sync.reload).to be_failed
    expect(sync.error_message).to eq('Invalid API key')
  end

  it 'does nothing for a sync that is no longer active' do
    sync.update_columns(status: 'completed')
    create(:customer, password: nil, password_confirmation: nil)

    described_class.perform_now(sync.id)

    expect(Spree::CreditCard.count).to eq(0)
  end
end
