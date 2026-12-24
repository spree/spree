require 'spec_helper'

RSpec.shared_examples 'a payment processing host' do
  describe '#process_payments!' do
    let!(:record) { new_record_with_line_items }
    let!(:payment) do
      payment = create_payment(record, amount: 10, status: payment_state)
      record.payments << payment
      payment
    end

    let(:payment_state) { 'checkout' }
    let(:unprocessed_payments) { [payment] }
    let(:pending_payments) { [] }
    let(:total) { 10 }

    before do
      allow(record).to receive_messages(
        unprocessed_payments: unprocessed_payments,
        pending_payments: pending_payments,
        total: total
      )
    end

    it 'processes the payments' do
      expect(Spree::Payments::Process).to receive(:call).with(payment: payment, action: nil).and_return(double(failure?: false))
      expect(record.process_payments!).to be_truthy
    end

    # Regression spec for https://github.com/spree/spree/issues/5436
    it 'raises an error if there are no payments to process' do
      allow(record).to receive_messages unprocessed_payments: []
      expect(Spree::Payments::Process).not_to receive(:call)
      expect(record.process_payments!).to be_falsey
    end

    context 'when there are pending payments' do
      let(:payment_state) { 'pending' }
      let(:pending_payments) { [payment] }
      let(:unprocessed_payments) { [] }

      it 'skips processing the payments' do
        expect(Spree::Payments::Process).not_to receive(:call)
        expect(record.process_payments!).to be_nil
      end

      context 'when there is other unprocessed payment' do
        let(:other_payment) { create_payment(record, amount: 5, status: 'checkout') }
        let(:unprocessed_payments) { [other_payment] }
        let(:total) { 15 }

        before do
          record.payments << other_payment
        end

        it 'processes only the other payment' do
          expect(Spree::Payments::Process).to receive(:call).once
            .with(payment: other_payment, action: nil).and_return(double(failure?: false))

          expect(record.process_payments!).to be_truthy
        end
      end
    end

    context 'when a payment raises a GatewayError' do
      before do
      expect(Spree::Payments::Process).to receive(:call)
        .and_return(double(failure?: true, error: double(value: 'card declined')))
    end

      it 'returns false' do
        expect(record.process_payments!).to be false
      end

      it 'records the gateway message so completion can report it' do
        record.process_payments!

        expect(record.errors[:base]).to be_present
      end
    end

    # Regression spec for https://github.com/spree/spree/issues/8148.
    # events: true — the record learns its payment_total from payment
    # events now, and they are disabled by default in the test environment.
    it 'updates the record with correct payment total', events: true do
      stub_store_preferences(capture_method: 'checkout')
      record.process_payments!

      expect(payment).to be_completed
      # reload: the subscriber that writes payment_total holds its own
      # instance of this record, so the one here does not see the change.
      expect(record.reload.payment_total).to eq payment.amount
    end
  end

  describe '#authorize_payments!' do
    subject { record.authorize_payments! }

    let(:record) { new_record_with_line_items }
    let(:payment) do
      Spree::Payment.create!(
        order: spree_orders(:placed),
        payment_method: spree_payment_methods(:credit_card),
        source: valid_card,
        amount: 45.75,
        response_code: 'BGS-1'
      )
    end

    before { allow(record).to receive_messages unprocessed_payments: [payment], total: 10 }

    it 'processes payments with authorize!' do
      expect(Spree::Payments::Process).to receive(:call).with(payment: payment, action: :authorize).and_return(double(failure?: false))
      subject
    end

    it { is_expected.to be_truthy }
  end

  describe '#capture_payments!' do
    subject { record.capture_payments! }

    let(:record) { new_record_with_line_items }
    let(:payment) do
      Spree::Payment.create!(
        order: spree_orders(:placed),
        payment_method: spree_payment_methods(:credit_card),
        source: valid_card,
        amount: 45.75,
        response_code: 'BGS-2'
      )
    end

    before { allow(record).to receive_messages unprocessed_payments: [payment], total: 10 }

    it 'processes payments with purchase!' do
      expect(Spree::Payments::Process).to receive(:call).with(payment: payment, action: :purchase).and_return(double(failure?: false))
      subject
    end

    it { is_expected.to be_truthy }
  end

  describe '#pending_payments / #unprocessed_payments' do
    let(:record) { new_record_with_line_items }

    it 'partitions payments by state' do
      # Pending first — on a cart, creating a new payment invalidates existing
      # checkout-state payments (Payment#invalidate_old_payments).
      pending_payment = create_payment(record, amount: 5, status: 'pending')
      checkout_payment = create_payment(record, amount: 5, status: 'checkout')

      expect(record.pending_payments).to contain_exactly(pending_payment)
      expect(record.unprocessed_payments).to contain_exactly(checkout_payment)
    end
  end

  describe '#amount_left_to_pay' do
    let(:record) { new_record_with_line_items }

    before { record.update_columns(total: BigDecimal('49.99'), payment_total: 0) }

    it 'is the outstanding balance when nothing is recorded' do
      expect(record.amount_left_to_pay).to eq(BigDecimal('49.99'))
    end

    it 'takes off live payments not yet settled, and leaves out invalid ones' do
      create_payment(record, amount: 40, status: 'pending')
      create_payment(record, amount: 5, status: 'void')

      expect(record.amount_left_to_pay).to eq(BigDecimal('9.99'))
    end

    it 'is never negative' do
      create_payment(record, amount: 40, status: 'pending')
      record.update_columns(payment_total: 20)

      expect(record.amount_left_to_pay).to eq(0)
    end
  end

  describe '#payment_methods' do
    let(:record) { new_record_with_line_items }
    let(:store) { record.store }

    it 'lists active front-end methods available for this record' do
      available = Spree::Gateway::Bogus.create!(name: 'Credit Card 1', store: store)
      inactive = Spree::Gateway::Bogus.create!(name: 'Credit Card 2', store: store, active: false)
      back_office_only = Spree::Gateway::Bogus.create!(name: 'Credit Card 3', store: store, storefront_visible: false)

      expect(record.payment_methods).to include(available)
      expect(record.payment_methods).not_to include(inactive)
      expect(record.payment_methods).not_to include(back_office_only)
    end

    it 'excludes methods that report themselves unavailable for the record' do
      unavailable = Spree::Gateway::Bogus.create!(name: 'Credit Card 4', store: store)
      allow_any_instance_of(unavailable.class).to receive(:available_for_order?).and_return(false)

      expect(record.payment_methods).not_to include(unavailable)
    end

    it 'never lists store credit, which is applied through its own endpoint' do
      store_credit_method = Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit 1', auto_capture: true, store: store)
      customer = spree_customers(:jane)
      record.update!(customer: customer)
      Spree::StoreCredit.create!(
        amount: 150,
        created_by: spree_admin_users(:admin),
        customer: customer,
        store: store,
        currency: record.currency
      )

      expect(store_credit_method.available_for_order?(record)).to be(true)
      expect(record.payment_methods).not_to include(store_credit_method)
    end

    it 'offers a method only when every rule passes' do
      channel = Spree::Channel.create!(name: 'Channel 1', code: 'channel-1', store: store)
      other_channel = Spree::Channel.create!(name: 'Channel 2', code: 'channel-2', store: store)
      record.update!(channel: channel)
      restricted = Spree::Gateway::Bogus.create!(name: 'Credit Card 5', store: store)
      rule = Spree::PaymentMethodRules::ChannelRule.create!(payment_method: restricted, preferred_channel_ids: [other_channel.id])

      expect(record.payment_methods).not_to include(restricted)

      rule.update!(preferred_channel_ids: [channel.id])
      expect(record.reload.payment_methods).to include(restricted)
    end
  end

  describe '#payment_required?' do
    let(:record) { new_record_with_line_items }

    context 'total is zero' do
      before { allow(record).to receive_messages(total: 0) }

      it { expect(record.payment_required?).to be false }
    end

    context 'total > zero' do
      before { allow(record).to receive_messages(total: 1) }

      it { expect(record.payment_required?).to be true }
    end
  end

  describe '#confirmation_required?' do
    subject { record.confirmation_required? }

    let(:record) { new_record_with_line_items }

    it 'is computed from data only' do
      expect(record.class.new.confirmation_required?).to be(false)
    end

    context "when the store's always_include_confirm_step is on" do
      before { stub_store_preferences(always_include_confirm_step: true) }

      it 'returns true if payments empty' do
        expect(record.class.new(store: @default_store).confirmation_required?).to be(true)
      end
    end

    context "when the store's always_include_confirm_step is off" do
      it 'returns false if payments empty' do
        expect(record.class.new(store: @default_store).confirmation_required?).to be(false)
      end

      it 'does not bomb out with an unpersisted payment' do
        blank_record = record.class.new
        blank_record.payments.build

        expect(blank_record.confirmation_required?).to be(false)
      end
    end

    context 'when the payment does not require confirmation' do
      before do
        record.update_column(:total, 50)
        create_payment(record, amount: 50)

        allow_any_instance_of(Spree::Gateway::Bogus).to receive(:confirmation_required?).and_return(false)
      end

      it { is_expected.to be(false) }
    end

    context 'when at least one payment method requires confirmation' do
      before do
        record.update_column(:total, 50)
        create_payment(record, amount: 50)
      end

      it { is_expected.to be(true) }
    end
  end
end

RSpec.describe Spree::Purchase::PaymentProcessing do
  use_record_fixtures

  # One the gateway accepts.
  def valid_card
    Spree::CreditCard.create!(
      payment_method: spree_payment_methods(:credit_card),
      number: '4111111111111111',
      verification_value: 123,
      month: 12,
      year: 1.year.from_now.year,
      name: 'Spree Commerce'
    )
  end

  def create_payment(record, **attributes)
    Spree::Payment.create!(
      "#{record.model_name.element}": record,
      payment_method: spree_payment_methods(:credit_card),
      source: valid_card,
      **attributes
    )
  end

  context 'included in Spree::Cart' do
    def new_record_with_line_items
      spree_carts(:filled)
    end

    it_behaves_like 'a payment processing host'
  end

  context 'included in Spree::Order' do
    def new_record_with_line_items
      spree_orders(:draft)
    end

    it_behaves_like 'a payment processing host'

    it 'bridges the deprecated collect_frontend_payment_methods to payment_methods' do
      order = new_record_with_line_items
      available = Spree::Gateway::Bogus.create!(name: 'Credit Card 6', store: order.store)

      expect(Spree::Deprecation).to receive(:warn).with(/collect_frontend_payment_methods/)
      expect(order.collect_frontend_payment_methods).to include(available)
    end
  end
end
