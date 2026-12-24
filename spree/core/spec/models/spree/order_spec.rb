require 'spec_helper'

class FakeCalculator < Spree::Calculator
  def compute(_computable)
    5
  end
end

describe Spree::Order, type: :model do
  use_record_fixtures

  let(:new_record) { Spree::Order.new(email: 'buyer@example.com', currency: 'USD') }

  it_behaves_like 'lifecycle events'

  let(:user) { spree_customers(:jane) }
  let!(:store) { @default_store }
  let(:order) { spree_orders(:empty).tap { |order| order.update!(customer: user) } }

  before do
    allow(Spree.customer_class).to receive_messages(current: Spree.customer_class.new(
      email: 'customer1@example.com',
      password: 'secret123',
      first_name: 'Jane',
      last_name: 'Doe'
    ))
  end

  def create_fulfillment(**attributes)
    Spree::Fulfillment.create!(order: order, stock_location: spree_stock_locations(:warehouse), cost: 100, **attributes)
  end

  def create_return
    fulfillment_item = order.fulfillment_items.first
    Spree::Return.create!(
      order: order,
      stock_location: spree_stock_locations(:warehouse),
      return_line_items: [Spree::ReturnLineItem.new(
        fulfillment_item: fulfillment_item,
        line_item: fulfillment_item.line_item,
        variant: fulfillment_item.variant,
        quantity: 1
      )]
    )
  end

  def pay_with_store_credit(**attributes)
    Spree::Payment.create!(
      order: order,
      payment_method: Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit', auto_capture: true),
      source: Spree::StoreCredit.create!(customer: order.customer, amount: 150, currency: 'USD'),
      **attributes
    )
  end

  def create_promotion(action_class, amount: nil, **attributes)
    promotion = Spree::Promotion.create!(name: 'Promo', starts_at: 1.hour.ago, **attributes)
    action = action_class.new(promotion: promotion)
    action.calculator = Spree::Calculator::FlatRate.new(preferred_amount: amount) if amount
    action.save!
    promotion
  end

  # One fulfillment and the given number of lines, 10 dollars each.
  def order_with_lines(count)
    spree_orders(:draft).tap do |order|
      (count - 1).times { Spree::LineItem.create!(order: order, variant: spree_variants(:shirt), quantity: 1, price: 10) }
      order.reload.recalculate_totals!
    end
  end

  it_behaves_like 'metadata'
  it_behaves_like 'a purchase carrying a PO reference' do
    subject(:purchase) { spree_orders(:empty) }
  end

  describe 'Validations' do
    describe '#email' do
      it 'is not required on drafts' do
        expect(Spree::Order.new(customer: spree_customers(:jane), store: store, email: nil)).to be_valid
      end

      it 'is required once placed' do
        order = spree_orders(:other_empty).tap { |order| order.update!(email: 'buyer@example.com') }
        order.assign_attributes(email: nil, status: 'placed', completed_at: Time.current)

        expect(order).not_to be_valid
        expect(order.errors[:email]).to be_present
      end

      it 'keeps a placed order with a previously accepted email saveable' do
        order = spree_orders(:other_empty).tap { |order| order.update!(email: 'buyer@example.com', status: 'placed', completed_at: Time.current) }
        order.update_column(:email, 'legacy..buyer@example.com')

        expect(order.reload).to be_valid
      end

      it 'rejects a malformed email kept from the draft when the order is placed' do
        order = spree_orders(:other_empty).tap { |order| order.update!(email: 'buyer@example.com') }
        order.update_column(:email, 'not-an-email')
        order.assign_attributes(status: 'placed', completed_at: Time.current)

        expect(order).not_to be_valid
        expect(order.errors[:email]).to be_present
      end

      it 'deprecates require_email in favour of email_required?' do
        order = Spree::Order.new(customer: spree_customers(:jane), store: store, status: 'placed')

        expect(Spree::Deprecation).to receive(:warn).with(/require_email is deprecated/)
        expect(order.send(:require_email)).to be(true)
        expect(Spree::Order.new(customer: spree_customers(:sam), store: store).email_required?).to be(false)
      end

      it 'rejects a malformed email when required' do
        order = spree_orders(:other_empty).tap { |order| order.update!(email: 'buyer@example.com') }
        order.assign_attributes(email: 'not-an-email', status: 'placed', completed_at: Time.current)

        expect(order).not_to be_valid
        expect(order.errors[:email]).to be_present
      end

      it 'rejects an email longer than 254 characters when required' do
        order = spree_orders(:other_empty).tap { |order| order.update!(email: 'buyer@example.com') }
        order.assign_attributes(email: "#{'a' * 250}@x.com", status: 'placed', completed_at: Time.current)

        expect(order).not_to be_valid
      end
    end
  end

  describe 'Scopes' do
    let!(:user) { spree_customers(:sam) }
    let!(:completed_order) { spree_orders(:other_empty).tap { |order| order.update!(customer: user, completed_at: Time.current) } }
    let!(:incompleted_order) { spree_orders(:third_empty).tap { |order| order.update!(customer: user, completed_at: nil) } }
    let!(:canceled_order) { spree_orders(:draft).tap { |order| order.update!(customer: user, status: 'canceled', canceled_at: Time.current) } }

    describe '.complete' do
      it { expect(Spree::Order.complete).to include completed_order }
      it { expect(Spree::Order.complete).not_to include incompleted_order }
    end

    describe '.incomplete' do
      it { expect(Spree::Order.incomplete).to include incompleted_order }
      it { expect(Spree::Order.incomplete).not_to include completed_order }
    end

    describe '.not_canceled' do
      it { expect(Spree::Order.not_canceled).not_to include canceled_order }
    end

    describe '.for_channel' do
      let!(:channel) { Spree::Channel.create!(name: 'Channel 1', code: 'channel-1') }
      let!(:channeled_order) { spree_orders(:empty).tap { |order| order.update!(customer: user, channel: channel) } }

      it 'filters by the given channel and returns all orders for nil' do
        expect(described_class.for_channel(channel)).to contain_exactly(channeled_order)
        expect(described_class.for_channel(nil)).to include(channeled_order, completed_order)
      end
    end

    describe '.search' do
      let!(:order_1) { order_from(:empty, number: 'R100', email: 'don.roe@example.com', first_name: 'Don', last_name: 'Roe') }
      let!(:order_2) { order_from(:unpacked, number: 'R101', email: 'jane.gone@example.com', first_name: 'Jane', last_name: 'Gone') }
      let!(:order_3) { order_from(:other_unpacked, number: 'R200', email: 'mary.moe@example.com', first_name: 'Mary', last_name: 'Moe') }
      let!(:order_4) { order_from(:placed, number: 'R300', email: 'johndoe@example.com', first_name: 'Ayn', last_name: 'Rand') }
      let!(:order_5) { order_from(:other_placed, number: 'R400', email: 'john_doe@example.com', first_name: 'John', last_name: 'Doe') }

      def order_from(fixture, number:, email:, **name)
        spree_orders(fixture).tap do |order|
          order.bill_address.update!(name)
          order.update!(number: number, email: email)
        end
      end

      it 'returns no orders for a non-string query' do
        expect(described_class.search(true)).to be_empty
        expect(described_class.search(nil)).to be_empty
      end

      it 'returns orders based on an email' do
        expect(described_class.search('don.roe@example.com')).to eq([order_1])
        expect(described_class.search('jane.gone@example.com')).to eq([order_2])
        expect(described_class.search('johndoe@example.com')).to eq([order_4])
        expect(described_class.search('john_doe@example.com')).to eq([order_5])
        expect(described_class.search('mary.moe@')).to eq([])
      end

      # An app may encrypt the column, deterministically so it can still be
      # looked up. SQL then only ever sees ciphertext.
      context 'when the app encrypts email' do
        let(:order_class) do
          stub_const('EncryptedEmailOrder', Class.new(described_class) do
            self.table_name = Spree::Order.table_name
            encrypts :email, deterministic: true, downcase: true
          end)
        end

        before { order_class.find(order_1.id).update_columns(email: 'don.roe@example.com') }

        it 'returns orders based on an email, whatever the case' do
          stored = order_class.connection.select_value(order_class.unscoped.where(id: order_1.id).select(:email).to_sql)
          expect(stored).not_to include('example.com')

          expect(order_class.search('Don.Roe@Example.com').ids).to eq([order_1.id])
        end
      end

      it 'returns orders based on the first name' do
        expect(described_class.search('don')).to eq([order_1])
        expect(described_class.search('jan')).to eq([order_2])
        expect(described_class.search('greg')).to eq([])
      end

      it 'returns orders based on the last name' do
        expect(described_class.search('ro')).to eq([order_1])
        expect(described_class.search('moe')).to eq([order_3])
        expect(described_class.search('smith')).to eq([])
      end

      it 'returns orders based on the full name' do
        expect(described_class.search('don ro')).to eq([order_1])
        expect(described_class.search('ane gon')).to eq([order_2])
        expect(described_class.search('mary moe')).to eq([order_3])
        # `match_array`, not `eq`: the scope carries no ORDER BY, so PostgreSQL
        # is free to return these two rows either way round and an ordered
        # comparison fails intermittently on the same records transposed.
        expect(described_class.search('jane moe')).to match_array([order_2, order_3])
        expect(described_class.search('greg smith')).to eq([])
      end

      # An accountant holds our number or their own purchase order, and either
      # has to find the same transaction.
      it 'returns orders based on the buyer purchase order number' do
        order_1.update!(po_number: 'PO-4471')

        expect(described_class.search('PO-4471')).to eq([order_1])
        expect(described_class.search('4471')).to eq([order_1])
        expect(described_class.search('PO-9999')).to eq([])
      end
    end
  end

  describe '#full_name' do
    subject { order.full_name }

    let(:order) { Spree::Order.new(customer: user, bill_address: bill_address, email: email) }

    let(:bill_address) { nil }
    let(:email) { 'john.doe@gmail.com' }

    context 'for an order with user' do
      let(:user) do
        Spree.customer_class.new(
          email: 'customer7@example.com',
          password: 'secret123',
          first_name: 'John',
          last_name: 'Doe'
        )
      end

      it { is_expected.to eq('John Doe') }

      context 'without name' do
        let(:user) do
          Spree.customer_class.new(
            email: 'customer8@example.com',
            password: 'secret123',
            first_name: nil,
            last_name: nil
          )
        end

        it { is_expected.to eq('john.doe@gmail.com') }
      end
    end

    context 'for a guest order' do
      let(:user) { nil }

      it { is_expected.to eq('john.doe@gmail.com') }

      context 'with billing address' do
        let(:bill_address) do
          Spree::Address.new(
            address1: '6 Lovely Street',
            city: 'New York',
            country_code: 'US',
            state_code: 'NY',
            postal_code: '10118',
            company: 'Company',
            phone: '555-555-0199',
            first_name: 'Jane',
            last_name: 'Dane'
          )
        end

        it { is_expected.to eq('Jane Dane') }
      end
    end
  end

  describe '#recalculate_totals!' do
    let(:order) { spree_orders(:draft) }

    it 'recalculates and persists totals through the RecalculateTotals flow' do
      expected_total = order.total
      order.update_columns(item_total: 0, total: 0)

      order.recalculate_totals!

      expect(order.reload.item_total).to eq(order.line_items.sum(&:amount))
      expect(order.total).to eq(expected_total)
    end
  end

  describe '#allow_cancel?' do
    context 'when all shipments are canceled or ready' do
      before do
        order.update_columns(status: 'placed', completed_at: Time.current)
        order.fulfillments.delete_all

        create_fulfillment(status: 'canceled')
        create_fulfillment(status: 'unfulfilled')
      end

      it 'returns true' do
        expect(order.reload.allow_cancel?).to eq true
      end
    end
  end

  describe '#cancel' do
    let(:order) { spree_orders(:placed) }
    let!(:payment) do
      Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-1',
        order: order,
        amount: order.total,
        status: 'completed'
      )
    end
    let(:payment_method) { double }

    it 'marks the payments as void' do
      allow_any_instance_of(Spree::Fulfillment).to receive(:refresh_rates).and_return(true)
      order.cancel
      order.reload

      expect(order.payments.first).to be_void
    end

    context 'with incomplete payments' do
      let!(:payment) do
        Spree::Payment.create!(
          payment_method: spree_payment_methods(:credit_card),
          source: spree_credit_cards(:ready_to_ship),
          order: order,
          amount: order.total - 10,
          status: 'pending',
          response_code: 'abc'
        )
      end
      let!(:other_payment) do
        Spree::Payment.create!(
          payment_method: spree_payment_methods(:credit_card),
          source: spree_credit_cards(:ready_to_ship),
          order: order,
          amount: 10,
          status: 'checkout',
          response_code: 'def'
        )
      end

      it 'marks the incomplete payments as void' do
        order.cancel

        expect(order.reload.payments).to all(be_void)
        expect(payment.reload).to be_void
        expect(other_payment.reload).to be_void
      end

      it 'voids transactions for incomplete payments' do
        order.cancel
        expect(order.reload.payments.pluck(:response_code)).to all(start_with('void-BGS-'))
      end
    end
  end

  describe '#after_cancel' do
    context 'when gift card is present' do
      let(:gift_card) { Spree::GiftCard.create!(amount: 110, amount_used: 110, status: :redeemed, redeemed_at: Time.current) }
      let(:order) { spree_orders(:placed).tap { |order| order.update!(gift_card: gift_card) } }
      let(:store_credit) do
        Spree::StoreCredit.create!(
          currency: 'USD',
          created_by: spree_admin_users(:admin),
          store: store,
          customer: nil,
          amount: 110,
          amount_used: 110,
          originator: gift_card
        )
      end
      let!(:payment) do
        pay_with_store_credit(source: store_credit, status: 'completed', amount: 110, response_code: '1-SC-20141111111111')
      end

      before do
        Spree::StoreCreditEvent.create!(
          store_credit: store_credit,
          action: Spree::StoreCredit::CAPTURE_ACTION,
          amount: 110,
          authorization_code: payment.response_code
        )
      end

      it 'handles additional actions' do
        order.cancel
        order.reload

        expect(order.status).to eq('canceled')
        expect(order.shipments).to all(have_attributes(state: 'canceled'))
        expect(order.payments.store_credits).to all(have_attributes(status: 'void'))
        expect(gift_card.reload.amount_used).to eq(0)
      end
    end
  end

  describe '#canceled_by' do
    subject { order.canceled_by(admin_user) }

    let(:admin_user) { spree_admin_users(:admin) }
    let(:order) { spree_orders(:placed) }

    before { allow(Spree::Deprecation).to receive(:warn) }

    context 'when canceled_at is not given' do
      it 'saves canceled_at to Time.current' do
        freeze_time do
          subject
          expect(order.reload.canceled_at.to_s).to eq Time.current.to_s
          expect(Spree::Deprecation).to have_received(:warn).with(/Order#canceled_by is deprecated/)
        end
      end
    end

    context 'when canceled_at is given' do
      it 'saves canceled_at to given time' do
        freeze_time do
          order.canceled_by(admin_user, Time.current - 1.day)
          expect(order.reload.canceled_at.to_s).to eq (Time.current - 1.day).to_s
        end
      end
    end

    context 'events', :events do
      let(:order) { spree_orders(:other_placed) }

      it 'publishes order.canceled event' do
        allow(Spree::Events).to receive(:publish)
        order.canceled_by(admin_user)
        expect(Spree::Events).to have_received(:publish).with('order.canceled', kind_of(Hash), hash_including(:notify_customer))
      end
    end
  end

  describe '#create' do
    let(:order) { Spree::Order.create }

    it 'creates a randomized 35 character token' do
      expect(order.token.size).to eq(35)
    end
  end

  context 'creates shipments cost' do
    let(:order) { spree_orders(:draft) }
    let(:shipment) { order.fulfillments.to_a.first }

    it 'update and persist totals' do
      expect(shipment).to receive :update_amounts
      expect(order).to receive :recalculate_totals!

      order.set_fulfillments_cost
    end
  end

  context 'insufficient_stock_lines' do
    let(:line_item) { spree_line_items(:unpacked) }

    before do
      allow(line_item).to receive_messages(insufficient_stock?: true)
      allow(order).to receive_messages(line_items: [line_item])
    end

    it 'returns line_item that has insufficient stock on hand' do
      expect(order.insufficient_stock_lines.size).to eq(1)
      expect(order.insufficient_stock_lines.include?(line_item)).to be true
    end
  end

  describe '#ensure_line_item_variants_are_not_discontinued' do
    subject { order.ensure_line_item_variants_are_not_discontinued }

    let(:order) { spree_orders(:draft) }

    before { allow(Spree::Deprecation).to receive(:warn) }

    context 'when variant is destroyed' do
      before do
        order.line_items.first.variant.discontinue!
      end

      it 'has error message' do
        subject
        expect(order.errors[:base]).to include(I18n.t('spree.discontinued_variants_present'))
      end

      it 'is false' do
        expect(subject).to be_falsey
      end
    end

    context 'when no variants are destroyed' do
      it 'is true' do
        expect(subject).to be_truthy
        expect(Spree::Deprecation).to have_received(:warn).with(/ensure_line_item_variants_are_not_discontinued is deprecated/)
      end
    end
  end

  describe '#ensure_line_items_are_in_stock' do
    subject { order.ensure_line_items_are_in_stock }

    before do
      allow(Spree::Deprecation).to receive(:warn)
      allow(order).to receive(:insufficient_stock_lines).and_return([true])
    end

    it 'has error message' do
      subject
      expect(order.errors[:base]).to include(I18n.t('spree.insufficient_stock_lines_present'))
      expect(Spree::Deprecation).to have_received(:warn).with(/ensure_line_items_are_in_stock is deprecated/)
    end

    it 'is false' do
      allow(order).to receive(:restart_checkout_flow)
      expect(subject).to be_falsey
    end
  end

  describe '#outstanding_balance' do
    let(:order) { spree_orders(:shipped) }
    let(:payment) { order.payments.completed.first }

    def refund(**attributes)
      Spree::Refund.create!(
        transaction_id: 'refund-7',
        reason: Spree::RefundReason.create!(name: 'Goodwill 7'),
        status: 'completed',
        payment: payment,
        amount: 25,
        **attributes
      )
      # What RecalculateTotals persists: payments less their refunds.
      order.update_columns(payment_total: order.total - 25)
    end

    # The customer was refunded for goods they sent back, so nothing is owed.
    it 'owes nothing once a return is refunded' do
      refund(originator: create_return)

      expect(order.outstanding_balance).to eq(0)
    end

    it 'owes what was refunded for nothing in return' do
      refund

      expect(order.outstanding_balance).to eq(25)
    end

    it 'refuses a payment charging again for the goods that came back' do
      refund(originator: create_return)

      expect(Spree::Payment.new(
               payment_method: spree_payment_methods(:credit_card),
               source: spree_credit_cards(:ready_to_ship),
               response_code: 'BGS-4',
               order: order,
               amount: 25
             )).not_to be_valid
    end

    it 'reads the same from refunds a list already loaded' do
      refund(originator: create_return)

      expect(Spree::Order.includes(:refunds).find(order.id).outstanding_balance).to eq(0)
    end
  end

  describe '#refunds_total' do
    let(:order) { spree_orders(:shipped) }
    let(:payment) { order.payments.completed.first }
    let(:returned) { create_return }

    before do
      Spree::Refund.create!(
        transaction_id: 'refund-1',
        reason: Spree::RefundReason.create!(name: 'Goodwill 1'),
        status: 'completed',
        payment: payment,
        amount: 5,
        originator: returned
      )
      Spree::Refund.create!(
        transaction_id: 'refund-2',
        reason: Spree::RefundReason.create!(name: 'Goodwill 2'),
        status: 'completed',
        payment: payment,
        amount: 3,
        originator: returned
      ).update_column(:status, nil)
      Spree::Refund.create!(
        transaction_id: 'refund-3',
        reason: Spree::RefundReason.create!(name: 'Goodwill 3'),
        status: 'requested',
        payment: payment,
        amount: 2,
        originator: returned
      )
      Spree::Refund.create!(
        transaction_id: 'refund-4',
        reason: Spree::RefundReason.create!(name: 'Goodwill 4'),
        status: 'failed',
        failure_reason: 'Refused by the provider',
        payment: payment,
        amount: 1,
        originator: returned
      )
    end

    it 'counts completed and empty refunds only' do
      expect(order.refunds_total).to eq(8)
      expect(order.returned_items_refund_total).to eq(8)
    end

    it 'reads the same from refunds a list already loaded' do
      loaded = Spree::Order.includes(:refunds).find(order.id)

      expect(loaded.refunds_total).to eq(8)
      expect(loaded.returned_items_refund_total).to eq(8)
    end
  end

  describe '#display_total' do
    it 'returns the value as a spree money' do
      order.total = 10.55
      expect(order.display_total).to eq(Spree::Money.new(10.55))
    end
  end

  describe '#tax_address' do
    subject { order.tax_address }

    before { stub_store_preferences(order.store, tax_using_ship_address: tax_using_ship_address) }

    context 'when tax_using_ship_address is true' do
      let(:tax_using_ship_address) { true }

      it 'returns ship_address' do
        expect(subject).to eq(order.ship_address)
      end
    end

    context 'when tax_using_ship_address is not true' do
      let(:tax_using_ship_address) { false }

      it 'returns bill_address' do
        expect(subject).to eq(order.bill_address)
      end
    end
  end

  # The deprecated twin of #payment_methods; it must keep matching its
  # replacement until it is removed in 6.3.
  describe '#collect_payment_methods' do
    it 'includes an active storefront-visible method' do
      payment_method = store.payment_methods.create!(name: 'Fake', active: true, storefront_visible: true)

      expect(Spree::Deprecation).to receive(:warn).with(/collect_payment_methods is deprecated/)
      expect(order.send(:collect_payment_methods)).to include(payment_method)
    end
  end

  # Regression test for #4199
  describe '#collect_frontend_payment_methods' do
    let(:store_2) { spree_stores(:other) }
    let(:order_from_different_store) do
      Spree::Order.create!(
        email: 'buyer@example.com',
        customer: Spree.customer_class.create!(email: 'customer9@example.com', password: 'secret123', first_name: 'Jane', last_name: 'Doe',
                                               store: store_2),
        store: store_2
      )
    end

    it 'does not include a payment method from different stores' do
      payment_method = store_2.payment_methods.create!(name: 'Fake', active: true)
      expect(Spree::Deprecation).to receive(:warn).with(/collect_frontend_payment_methods is deprecated/).twice
      expect(order.collect_frontend_payment_methods).not_to include(payment_method)

      expect(order_from_different_store.collect_frontend_payment_methods).to include(payment_method)
    end
  end

  describe '#apply_free_shipping_promotions' do
    it 'calls out to the FreeShipping promotion handler' do
      expect(Spree::PromotionHandler::FreeShipping).to receive(:new).and_return(handler = double)
      expect(handler).to receive(:activate)
      expect(order).to receive(:recalculate_totals!)

      order.apply_free_shipping_promotions
    end
  end

  describe '#products' do
    let(:variant1) { spree_variants(:large_mug) }
    let(:variant2) { spree_variants(:large_hoodie) }
    let!(:line_items) do
      [
        Spree::LineItem.create!(order: order, variant: variant1, quantity: 1, price: 10),
        Spree::LineItem.create!(order: order, variant: variant2, quantity: 2, price: 10)
      ]
    end

    before { allow(order).to receive_messages(line_items: line_items) }

    context 'match line item with options' do
      before do
        Spree.line_item_comparison_hooks << :foos_match
      end

      after do
        # reset to avoid test pollution
        Spree.line_item_comparison_hooks = Set.new
      end

      it 'matches line item when options match' do
        allow(order).to receive(:foos_match).and_return(true)
        expect(Spree.cart_compare_line_items_service.new.call(order: order, line_item: line_items.first, options: { foos: { bar: :zoo } }).value).to be true
      end

      it 'does not match line item without options' do
        allow(order).to receive(:foos_match).and_return(false)
        expect(Spree.cart_compare_line_items_service.new.call(order: order, line_item: line_items.first).value).to be false
      end
    end
  end

  describe '#associate_customer!' do
    let(:user) do
      spree_customers(:sam).tap do |customer|
        spree_addresses(:home, :office).each { |address| address.update!(owner: customer) }
        customer.update!(ship_address: spree_addresses(:home), bill_address: spree_addresses(:office))
      end
    end
    let(:email) { user.email }
    let(:bill_address) { user.bill_address }
    let(:ship_address) { user.ship_address }
    let(:override_email) { true }

    let(:order) { Spree::Order.new(order_attributes) }

    # The user-default ship address only copies onto records needing
    # physical delivery (Spree::Carts::Associate).
    before { allow(order).to receive(:delivery_step_required?).and_return(true) }

    it 'does not copy the ship address onto a record without physical delivery' do
      empty_order = spree_orders(:empty).tap { |order| order.update!(customer: nil, ship_address: nil) }

      empty_order.associate_customer!(user)

      expect(empty_order.reload.customer).to eq(user)
      expect(empty_order.ship_address_id).to be_nil
    end

    let(:order_attributes) do
      {
        customer: nil,
        email: nil,
        bill_address: nil,
        ship_address: nil
      }
    end

    def assert_expected_order_state
      expect(order.customer).to eql(user)
      expect(order.customer_id).to eql(user.id)

      expect(order.email).to eql(email)

      expect(order.bill_address).to eql(bill_address)
      expect(order.bill_address_id).to eql(bill_address&.id)

      expect(order.ship_address).to eql(ship_address)
      expect(order.ship_address_id).to eql(ship_address&.id)
    end

    shared_examples_for '#associate_customer!' do |persisted = false|
      it 'associates a user to an order' do
        order.associate_customer!(user, override_email)
        assert_expected_order_state
      end

      unless persisted
        it 'does not persist the order' do
          expect { order.associate_customer!(user) }.
            not_to change(order, :persisted?).
            from(false)
        end
      end
    end

    context 'when email is set' do
      let(:order_attributes) { super().merge(email: 'test@example.com') }

      context 'when email should be overridden' do
        it_behaves_like '#associate_customer!'
      end

      context 'when email should not be overridden' do
        let(:override_email) { false }
        let(:email) { 'test@example.com' }

        it_behaves_like '#associate_customer!'
      end
    end

    context 'when bill_address is set' do
      let(:order_attributes) { super().merge(bill_address: bill_address) }
      let(:bill_address) do
        Spree::Address.new(
          first_name: 'John',
          last_name: 'Doe',
          address1: '7 Lovely Street',
          city: 'New York',
          country_code: 'US',
          state_code: 'NY',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199'
        )
      end

      it_behaves_like '#associate_customer!'
    end

    context 'when ship_address is set' do
      let(:order_attributes) { super().merge(ship_address: ship_address) }
      let(:ship_address) do
        Spree::Address.new(
          first_name: 'John',
          last_name: 'Doe',
          address1: '8 Lovely Street',
          city: 'New York',
          country_code: 'US',
          state_code: 'NY',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199'
        )
      end

      it_behaves_like '#associate_customer!'
    end

    context 'when the user is not persisted' do
      let(:user) { Spree.customer_class.new(email: 'new@example.com', password: 'secret123', first_name: 'Jane', last_name: 'Doe') }

      it 'does not persist the user' do
        expect { order.associate_customer!(user) }.
          not_to change(user, :persisted?).
          from(false)
      end

      it_behaves_like '#associate_customer!'
    end

    context 'when the order is persisted' do
      let(:order) { spree_orders(:empty).tap { |order| order.update!(order_attributes) } }

      it 'associates a user to a persisted order' do
        order.associate_customer!(user)
        order.reload
        assert_expected_order_state
      end

      it 'does not persist other changes to the order' do
        order.customer_note = 'unpersisted change'
        order.associate_customer!(user)
        order.reload
        expect(order.customer_note).to be_blank
      end

      it 'does not change any other orders' do
        other = spree_orders(:other_empty)
        order.associate_customer!(user)
        expect(other.reload.customer).not_to eql(user)
      end

      it 'is not affected by scoping' do
        order.class.where.not(id: order).scoping do
          order.associate_customer!(user)
        end
        order.reload
        assert_expected_order_state
      end

      it_behaves_like '#associate_customer!', true
    end

    context 'events', :events do
      let(:order) { spree_orders(:empty).tap { |order| order.update!(order_attributes) } }

      it 'publishes order.updated event' do
        expect(order).to receive(:publish_event).with('order.updated')
        order.associate_customer!(user)
      end
    end
  end

  describe '#disassociate_customer!' do
    let(:order) { spree_orders(:draft) }
    let(:expected_order_attributes) do
      {
        customer: nil,
        customer_id: nil,
        email: nil,
        created_by: nil,
        created_by_id: nil,
        bill_address: nil,
        bill_address_id: nil,
        ship_address: nil,
        ship_address_id: nil
      }
    end

    it 'disassociates a user from an order' do
      order.disassociate_customer!
      expect(order).to have_attributes(expected_order_attributes)
    end
  end

  describe '#considered_risky!' do
    let(:order) { spree_orders(:placed) }

    it 'sets considered_risky to true' do
      order.considered_risky!
      expect(order.reload.considered_risky).to be true
    end

    context 'events', :events do
      it 'publishes order.updated event' do
        expect(order).to receive(:publish_event).with('order.updated')
        order.considered_risky!
      end
    end
  end

  describe '#approve!' do
    let(:order) { spree_orders(:placed) }

    before do
      order.update_column(:considered_risky, true)
    end

    it 'sets considered_risky to false' do
      order.approve!
      expect(order.reload.considered_risky).to be false
    end
  end

  describe '#ensure_updated_fulfillments' do
    let(:order) { spree_orders(:draft) }

    context 'when order has shipments and is not completed' do
      let(:express) do
        Spree::DeliveryMethod.create!(
          calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
          name: 'Express'
        ).tap do |method|
          method.calculator.preferred_amount = 15
          method.calculator.save
        end
      end

      before do
        express
        order.rebuild_fulfillments!
        fulfillment = order.fulfillments.first
        fulfillment.selected_delivery_rate_id = fulfillment.delivery_rates.find_by!(delivery_method: express).id
      end

      it 'rebuilds them, keeping the chosen rate and its price' do
        previous_ids = order.fulfillments.ids

        order.ensure_updated_fulfillments

        fulfillment = order.fulfillments.reload.first
        expect(previous_ids).not_to include(fulfillment.id)
        expect(fulfillment.selected_delivery_rate.delivery_method).to eq(express)
        expect(fulfillment.cost).to eq(15)
      end

      it 'keeps delivery when an item is added to the draft' do
        Spree.order_add_item_service.call(order: order, variant: order.line_items.first.variant, quantity: 1)

        expect(order.fulfillments.reload.first.selected_delivery_rate.delivery_method).to eq(express)
        expect(order.reload.delivery_total).to eq(15)
      end

      context 'events', :events do
        it 'publishes order.updated event' do
          expect(order).to receive(:publish_event).with('order.updated').at_least(:once)
          order.ensure_updated_fulfillments
        end
      end
    end

    context 'when order is completed' do
      let(:order) { spree_orders(:placed) }

      it 'does not destroy shipments' do
        expect { order.ensure_updated_fulfillments }.not_to change { order.shipments.count }
      end
    end
  end

  describe '#can_ship?' do
    let(:order) { Spree::Order.create }

    it 'is true for placed orders' do
      order.status = 'placed'
      expect(order.can_ship?).to be true
    end

    it 'is false for drafts and canceled orders' do
      order.status = 'draft'
      expect(order.can_ship?).to be false

      order.status = 'canceled'
      expect(order.can_ship?).to be false
    end
  end

  describe '#can_be_deleted?' do
    shared_examples 'cannot be destroyed' do
      it { expect(order.can_be_deleted?).to be false }
    end

    context 'when order is completed' do
      let(:order) { spree_orders(:placed) }

      it_behaves_like 'cannot be destroyed'
    end

    context 'when order has finalized payments' do
      let(:order) { spree_orders(:ready_to_ship) }

      it_behaves_like 'cannot be destroyed'
    end

    context 'when order is not completed and does not have finalized payments' do
      let(:order) { spree_orders(:other_empty) }

      it 'can be destroyed' do
        expect(order.can_be_deleted?).to be true
      end
    end
  end

  describe '#destroy record-state guard' do
    it 'refuses to destroy a completed order' do
      order = spree_orders(:placed)

      expect(order.destroy).to be false
      expect(order.errors[:base]).to be_present
      expect(order.reload).to be_persisted
    end

    it 'destroys an incomplete order without settled payments' do
      order = spree_orders(:other_empty)

      expect(order.destroy).to be_truthy
    end
  end

  describe '#uneditable?' do
    let(:order) { spree_orders(:other_empty) }

    it 'returns true when order is completed' do
      allow(order).to receive_messages(completed?: true)

      expect(order.uneditable?).to be true
    end

    it 'returns true when order is canceled' do
      allow(order).to receive_messages(canceled?: true)

      expect(order.uneditable?).to be true
    end

    it 'returns false when order is during checkout' do
      allow(order).to receive_messages(confirm?: true)

      expect(order.uneditable?).to be false
    end
  end

  describe '#allow_checkout?' do
    it 'is true if there are line_items in the order' do
      allow(order).to receive_message_chain(:line_items, :exists?).and_return(true)
      expect(order.checkout_allowed?).to be true
    end

    it 'is false if there are no line_items in the order' do
      allow(order).to receive_message_chain(:line_items, :exists?).and_return(false)
      expect(order.checkout_allowed?).to be false
    end
  end

  describe '#can_cancel?' do
    it 'is false for a canceled order' do
      order.status = 'canceled'
      order.shipment_state = 'ready'
      order.completed_at = Time.current
      expect(order.can_cancel?).to be false
    end

    it 'is true for completed order with no shipment' do
      order.status = 'placed'
      order.shipment_state = nil
      order.completed_at = Time.current
      expect(order.can_cancel?).to be true
    end
  end

  describe '#pre_tax_total' do
    let(:order) { spree_orders(:other_empty) }

    before do
      line_item = Spree::LineItem.create!(order: order, price: 10, quantity: 2, variant: spree_variants(:shirt))
      shipment = create_fulfillment(cost: 5)

      line_item.update(pre_tax_amount: 8.0)
      shipment.update(pre_tax_amount: 4.0)
    end

    it "sums all of the line items' and shipments pre tax amounts" do
      expect(order.pre_tax_total).to eq BigDecimal(12)
    end
  end

  describe '#analytics_subtotal' do
    let(:order) { spree_orders(:draft_pair) }

    before do
      order.update_column(:item_total, 100)
      order.line_items[0].update_column(:discount_total, 10)
      order.line_items[1].update_column(:discount_total, 5)
    end

    it 'returns the subtotal used for analytics integrations' do
      expect(order.analytics_subtotal).to eq(115)
    end
  end

  describe '#rebuild_fulfillments!' do
    it 'drops the external references of the fulfillments it replaces' do
      order = spree_orders(:ready_to_ship)
      old = order.fulfillments.first
      old.set_external_id('wms', 'SHIP-1')

      order.rebuild_fulfillments!

      expect(Spree::ExternalReference.where(resource_type: 'Spree::Fulfillment', resource_id: old.id)).to be_empty
    end

    context 'has unassociated inventory units' do
      let!(:inventory_unit) do
        Spree::FulfillmentItem.create!(
          variant: spree_variants(:shirt),
          line_item: spree_line_items(:unpacked),
          fulfillment: spree_fulfillments(:empty_parcel),
          quantity: 1,
          status: 'on_hand',
          order: subject
        )
      end

      before do
        inventory_unit.update_column(:shipment_id, nil)
      end

      context 'when shipped' do
        before do
          inventory_unit.update_column(:status, 'shipped')
        end

        it 'does not delete inventory_unit' do
          subject.rebuild_fulfillments!
          expect(inventory_unit.reload).to eq inventory_unit
        end
      end

      context 'when returned' do
        before do
          inventory_unit.update_column(:status, 'returned')
        end

        it 'does not delete inventory_unit' do
          subject.rebuild_fulfillments!
          expect(inventory_unit.reload).to eq inventory_unit
        end
      end

      context 'when on_hand' do
        before do
          inventory_unit.update_column(:status, 'on_hand')
        end

        it 'deletes inventory_unit' do
          subject.rebuild_fulfillments!
          expect { inventory_unit.reload }.to raise_error(ActiveRecord::RecordNotFound)
        end
      end

      context 'when backordered' do
        before do
          inventory_unit.update_column(:status, 'backordered')
        end

        it 'deletes inventory_unit' do
          subject.rebuild_fulfillments!
          expect { inventory_unit.reload }.to raise_error(ActiveRecord::RecordNotFound)
        end
      end
    end

    it 'assigns the routing strategy returned packages, mapped to shipments' do
      package = instance_double(Spree::Stock::Package)
      shipment = Spree::Fulfillment.new(stock_location: spree_stock_locations(:warehouse), cost: 100)
      allow(package).to receive(:to_fulfillment).and_return(shipment)

      strategy = instance_double(Spree::OrderRouting::Strategy::Rules)
      allow(strategy).to receive(:for_allocation).and_return([package])
      allow(subject).to receive(:order_routing_strategy).and_return(strategy)

      subject.rebuild_fulfillments!
      expect(subject.fulfillments).to eq [shipment]
    end
  end

  describe '#order_routing_strategy' do
    # Several examples register a stub strategy; snapshot and restore the global
    # registry so the mutation doesn't leak across examples.
    around do |example|
      registered = Spree.order_routing.strategies.dup
      example.run
      Spree.order_routing.strategies.replace(registered)
    end

    it 'instantiates the strategy class configured on the store' do
      strategy = order.order_routing_strategy
      expect(strategy).to be_a(Spree::OrderRouting::Strategy::Rules)
      expect(strategy.order).to eq(order)
    end

    it 'honors a custom registered store-level preference' do
      stub_const('CustomStrategy', Class.new(Spree::OrderRouting::Strategy::Base))
      Spree.order_routing.strategies << CustomStrategy
      # Use a transient store so the preference change rolls back with the
      # transaction; mutating @default_store would leak across examples.
      isolated_store = spree_stores(:other)
      isolated_store.update!(preferred_order_routing_strategy: 'CustomStrategy')
      isolated_order = Spree::Order.create!(email: 'buyer@example.com', store: isolated_store)

      expect(isolated_order.order_routing_strategy).to be_a(CustomStrategy)
    end

    it 'lets a channel preference override the store preference' do
      stub_const('ChannelStrategy', Class.new(Spree::OrderRouting::Strategy::Base))
      Spree.order_routing.strategies << ChannelStrategy
      isolated_store = spree_stores(:other)
      channel = isolated_store.channels.first
      channel.update!(preferred_order_routing_strategy: 'ChannelStrategy')
      isolated_order = Spree::Order.create!(email: 'buyer@example.com', store: isolated_store, channel: channel)

      expect(isolated_order.order_routing_strategy).to be_a(ChannelStrategy)
    end

    it 'falls back to the store preference when channel preference is blank' do
      isolated_store = spree_stores(:other)
      channel = isolated_store.channels.first
      isolated_order = Spree::Order.create!(email: 'buyer@example.com', store: isolated_store, channel: channel)

      expect(channel.preferred_order_routing_strategy).to be_blank
      expect(isolated_order.order_routing_strategy).to be_a(Spree::OrderRouting::Strategy::Rules)
    end

    it 'skips an unregistered channel preference and uses the store preference' do
      stub_const('StorePreferredStrategy', Class.new(Spree::OrderRouting::Strategy::Base))
      Spree.order_routing.strategies << StorePreferredStrategy
      isolated_store = spree_stores(:other)
      isolated_store.update!(preferred_order_routing_strategy: 'StorePreferredStrategy')
      channel = isolated_store.channels.first
      # Simulate a value persisted before it was unregistered (the model
      # validation rejects it now) — e.g. the internal Reducer collaborator.
      channel.preferred_order_routing_strategy = 'Spree::OrderRouting::Strategy::Reducer'
      channel.save!(validate: false)
      isolated_order = Spree::Order.create!(email: 'buyer@example.com', store: isolated_store, channel: channel)

      expect(isolated_order.order_routing_strategy).to be_a(StorePreferredStrategy)
    end

    it 'falls back to the default Rules strategy when the persisted value is unregistered' do
      isolated_store = spree_stores(:other)
      isolated_store.preferred_order_routing_strategy = 'Spree::OrderRouting::Strategy::Reducer'
      isolated_store.save!(validate: false)
      isolated_order = Spree::Order.create!(email: 'buyer@example.com', store: isolated_store)

      expect(isolated_order.order_routing_strategy).to be_a(Spree::OrderRouting::Strategy::Rules)
    end
  end

  describe '#inferred_preferred_stock_location_id' do
    let(:preferred) do
      Spree::StockLocation.create!(
        name: 'Location 1',
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false
      )
    end

    it 'returns the explicit value when set' do
      order.preferred_stock_location_id = preferred.id
      expect(order.inferred_preferred_stock_location_id).to eq(preferred.id)
    end

    it 'returns nil when nothing in the cascade is set' do
      expect(order.inferred_preferred_stock_location_id).to be_nil
    end
  end

  describe '#all_inventory_units_returned?' do
    subject { order.all_inventory_units_returned? }

    let(:order) { spree_orders(:draft_pair) }

    context 'all inventory units are returned' do
      before { order.inventory_units.update_all(status: 'returned') }

      it 'is true' do
        expect(subject).to eq true
      end
    end

    context 'some inventory units are returned' do
      before do
        order.inventory_units.first.update_attribute(:state, 'returned')
      end

      it 'is false' do
        expect(subject).to eq false
      end
    end

    context 'no inventory units are returned' do
      it 'is false' do
        expect(subject).to eq false
      end
    end
  end

  describe '#fully_discounted?' do
    let(:line_item) { Spree::LineItem.new(price: 10, quantity: 1) }
    let(:shipment) { Spree::Fulfillment.new(cost: 10) }
    let(:payment) { Spree::Payment.new(amount: 10) }

    before do
      allow(order).to receive(:line_items) { [line_item] }
      allow(order).to receive(:fulfillments) { [shipment] }
      allow(order).to receive(:payments) { [payment] }
    end

    context 'the order had no inventory-related cost' do
      before do
        # discount the cost of the line items
        allow(order).to receive(:adjustment_total).and_return(-5)
        allow(line_item).to receive(:adjustment_total).and_return(-5)

        # but leave some shipment payment amount
        allow(shipment).to receive(:adjustment_total).and_return(0)
      end

      it { expect(order.fully_discounted?).to eq true }
    end

    context 'the order had inventory-related cost' do
      before do
        # partially discount the cost of the line item
        allow(order).to receive(:adjustment_total).and_return(0)
        allow(line_item).to receive(:adjustment_total).and_return(-5)

        # and partially discount the cost of the shipment so the total
        # discount matches the item total for test completeness
        allow(shipment).to receive(:adjustment_total).and_return(-5)
      end

      it { expect(order.fully_discounted?).to eq false }
    end
  end

  describe '#promo_code' do
    context 'without promo code' do
      let(:order) { Spree::Order.new(store: store) }

      it 'returns nil' do
        expect(order.promo_code).to be_nil
      end
    end

    context 'with promo code' do
      let(:order) { spree_orders(:draft_pair) }
      let(:promotion) { create_promotion(Spree::Promotion::Actions::FreeShipping, code: 'GWP', kind: :coupon_code) }

      context 'with single coupon code' do
        before do
          order.coupon_code = promotion.code
          Spree::PromotionHandler::Coupon.new(order).apply
          order.reload
        end

        it 'returns the promotion code' do
          expect(order.promo_code).to eq('gwp')
        end
      end

      context 'with coupon code batches' do
        let(:promotion) { create_promotion(Spree::Promotion::Actions::FreeShipping, kind: :coupon_code, code: nil, multi_codes: true, number_of_codes: 1) }
        let(:coupon_code) { promotion.coupon_codes.first }

        before do
          order.coupon_code = coupon_code.code
          Spree::PromotionHandler::Coupon.new(order).apply
          order.reload
        end

        it 'returns the promotion code' do
          expect(order.promo_code).to eq(coupon_code.code)
          expect(coupon_code.reload.order).to eq(order)
        end

        it 'returns the same promotion code after line item removal' do
          Spree.order_remove_line_item_service.call(order: order, line_item: order.line_items.first)
          expect(order.reload.promo_code).to eq(coupon_code.code)
        end
      end
    end
  end


  describe '#credit_card_nil_payment' do
    let!(:order) { spree_orders(:draft_pair) }
    let!(:credit_card_payment_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 1') }
    let!(:store_credits) { pay_with_store_credit(amount: 45.75) }

    def attributes(amount = 0)
      { payments_attributes: [{ amount: amount, payment_method_id: credit_card_payment_method.id }] }
    end
    context 'when zero amount credit-card payment' do
      it 'expect not to build a new payment' do
        expect { order.assign_attributes(attributes) }.not_to change { order.payments.size }
      end
    end

    context 'when valid-amount(>0) creditcard payment' do
      it 'expect not to build a new payment' do
        expect { order.assign_attributes(attributes(10)) }.to change { order.payments.size }.by(1)
      end
    end
  end

  describe '#collect_backend_payment_methods' do
    let!(:order) { spree_orders(:draft_pair) }
    let!(:credit_card_payment_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 2') }
    let!(:store_credit_payment_method) { Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit 1', auto_capture: true) }
    let!(:inactive_payment_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 3', active: false) }

    it { expect(order.collect_backend_payment_methods).to include(credit_card_payment_method) }
    it { expect(order.collect_backend_payment_methods).not_to include(store_credit_payment_method) }
    it { expect(order.collect_backend_payment_methods).not_to include(inactive_payment_method) }
  end

  describe '#create_shipment_tax_charge!' do
    let(:provider) { instance_double(Spree::TaxProvider::Internal, estimate: nil) }

    # The order's own engine — selection is per-market since 6.0.
    before { allow(order).to receive(:tax_provider).and_return(provider) }

    context 'when order has shipments' do
      let!(:shipment) { create_fulfillment }

      it 'estimates tax over the fulfillments' do
        expect(provider).to receive(:estimate).with(order, [shipment], hash_including(:tax_date))
        order.create_shipment_tax_charge!
      end
    end

    context 'when order has no shipments' do
      it 'does not call the provider' do
        expect(provider).not_to receive(:estimate)
        order.create_shipment_tax_charge!
      end
    end
  end

  describe '#shipping_eq_billing_address' do
    let!(:order) { spree_orders(:other_empty) }

    context 'with only bill address' do
      it { expect(order.shipping_eq_billing_address?).to eq(false) }
    end

    context 'blank addresses' do
      before do
        order.bill_address = Spree::Address.new
        order.ship_address = Spree::Address.new
      end

      it { expect(order.shipping_eq_billing_address?).to eq(true) }
    end

    context 'no addresses' do
      before do
        order.bill_address = nil
        order.ship_address = nil
      end

      it { expect(order.shipping_eq_billing_address?).to eq(false) }
    end
  end

  describe '#destroying order will trigger ship and bill addresses destroy' do
    let!(:order) { spree_orders(:draft) }

    it { expect { order.destroy }.to change { Spree::Address.count }.by(-2) }
  end

  describe '#valid_promotions' do
    def create_discount(label, line_item, amount, action)
      Spree::Discount.create!(
        order: order,
        line_item: line_item,
        promotion_action: action,
        promotion: action.promotion,
        amount: amount,
        label: label,
        kind: 'promotion'
      )
    end

    let!(:order) { order_with_lines(10) }
    let(:line_item) { order.line_items.first }

    let(:zero_promo) { create_promotion Spree::Promotion::Actions::CreateAdjustment, amount: 0, starts_at: Time.current, code: 'Zero' }
    let(:order_promo) { create_promotion Spree::Promotion::Actions::CreateAdjustment, amount: 10, starts_at: Time.current, code: 'Order1' }
    let(:line_item_promo) { create_promotion Spree::Promotion::Actions::CreateItemAdjustments, amount: 10, starts_at: Time.current, code: 'LineItem' }

    context 'without promotions' do
      it 'expect to return an empty array' do
        expect(order.valid_promotions).to eq []
      end
    end

    context 'with promotions' do
      let!(:zero_discount) { create_discount('Zero discount', order.line_items.second, 0, zero_promo.actions.first) }
      let!(:order_discount) { create_discount('Discount', line_item, -50, order_promo.actions.first) }
      let!(:line_item_discount) { create_discount('Discount', order.line_items.third, -200, line_item_promo.actions.first) }

      before do
        [zero_promo, order_promo, line_item_promo].each do |promotion|
          promotion.orders << order
        end
      end

      it 'expect return valid order promotions' do
        expect(order.valid_promotions).to eq(order.order_promotions.where(promotion_id: [order_promo.id, line_item_promo.id]))
      end
    end
  end

  describe '#cart_promo_total' do
    subject { order.reload.cart_promo_total }

    let!(:order) { order_with_lines(10) }

    before { allow(Spree::Deprecation).to receive(:warn) }

    context 'without promotions' do
      it 'returns 0' do
        expect(subject).to eq(BigDecimal('0.00'))
        expect(Spree::Deprecation).to have_received(:warn).with(/cart_promo_total is deprecated/)
      end
    end

    context 'with promotions' do
      let(:free_shipping_promotion) { create_promotion(Spree::Promotion::Actions::FreeShipping, code: 'freeship', kind: :coupon_code) }
      let(:line_item_promotion) { create_promotion(Spree::Promotion::Actions::CreateItemAdjustments, code: 'li_discount', amount: 10) }
      let(:order_promotion) { create_promotion(Spree::Promotion::Actions::CreateAdjustment, code: 'discount', amount: 10) }

      context 'free shipping' do
        before do
          order.coupon_code = free_shipping_promotion.code
          Spree::PromotionHandler::Coupon.new(order).apply
        end

        it 'includes free shipping prromo' do
          expect(order.promotions).to include(free_shipping_promotion)
        end

        it 'returns 0' do
          expect(subject).to eq(BigDecimal('0.00'))
        end
      end

      context 'line item discount' do
        before do
          order.coupon_code = line_item_promotion.code
          Spree::PromotionHandler::Coupon.new(order).apply
        end

        it 'includes line item promo' do
          expect(order.promotions).to include(line_item_promotion)
        end

        it 'reeturns -100.0' do
          # 10 items x -10 discount
          expect(subject).to eq(BigDecimal('-100.00'))
        end
      end

      context 'order discount' do
        before do
          order.coupon_code = order_promotion.code
          Spree::PromotionHandler::Coupon.new(order).apply
        end

        it 'includes order promo' do
          expect(order.promotions).to include(order_promotion)
        end

        it 'reeturns -10.0' do
          expect(subject).to eq(BigDecimal('-10.00'))
        end
      end

      context 'multiple promotions' do
        before do
          free_shipping_promotion.activate(order: order)
          line_item_promotion.activate(order: order)
          order_promotion.activate(order: order)
          order.recalculate_totals!
        end

        it 'includes all promotions' do
          expect(order.promotions).to include(free_shipping_promotion, line_item_promotion, order_promotion)
        end

        # The line-item promotion fully discounts every line, so the
        # order-level promotion has no remaining base to distribute over —
        # discounts are clamped so no line goes below zero (6.0 behavior).
        it 'returns -100.00' do
          expect(subject).to eq(BigDecimal('-100.00'))
        end
      end
    end
  end

  describe '#has_free_shipping?' do
    subject { order.has_free_shipping? }

    let(:order) { order_with_lines(line_items_count) }
    let(:line_items_count) { 10 }

    context 'when promotion is applied' do
      let(:free_shipping_promotion) { create_promotion(Spree::Promotion::Actions::FreeShipping, code: 'freeship', kind: :coupon_code) }

      before do
        order.coupon_code = free_shipping_promotion.code
        Spree::PromotionHandler::Coupon.new(order).apply
      end

      it { is_expected.to be true }

      context 'when free shipping promotion has item total rule' do
        let(:free_shipping_promotion) do
          create_promotion(
            Spree::Promotion::Actions::FreeShipping,
            kind: :coupon_code,
            code: 'freeship',
            starts_at: 1.day.ago,
            expires_at: 1.day.from_now
          ).tap do |promotion|
            Spree::Promotion::Rules::ItemTotal.create!(
              promotion: promotion,
              preferred_operator_min: 'gte',
              preferred_operator_max: 'lte',
              preferred_amount_min: 10,
              preferred_amount_max: 110
            )
          end
        end

        context 'when order total is in defined range' do
          it { is_expected.to be true }
        end

        context 'when order total is not in defined range' do
          let(:line_items_count) { 15 }

          it { is_expected.to be false }
        end
      end
    end

    context 'when promotion is not applied' do
      it { is_expected.to be false }
    end
  end

  describe '#uppercase_number' do
    let(:order) { Spree::Order.new(customer: spree_customers(:jane), number: 'r1234') }

    it { expect { order.valid? }.to change(order, :number).to('R1234') }
  end

  describe 'bill_address_id=' do
    subject { order.bill_address_id = address.id }

    let(:user) { spree_customers(:sam) }
    let(:order) { spree_orders(:empty).tap { |order| order.update!(customer: user, bill_address: bill_address, ship_address: ship_address) } }
    let(:bill_address) do
      Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '9 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: user
      )
    end
    let(:ship_address) do
      Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '10 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: user
      )
    end
    let(:address) do
      Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '11 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: user
      )
    end

    it 'does not set address as user default bill address' do
      subject
      expect(user.bill_address_id).not_to eq address.id
    end

    context 'with guest user assigning the same existing address' do
      let(:user) { nil }
      let(:address) { bill_address }

      it 'does nothing' do
        expect { subject }.not_to(change { order.bill_address_id })
      end
    end
  end

  describe 'legacy delivery-predicate bridges' do
    it 'delegates #delivery_required? to #delivery_step_required? with a deprecation warning' do
      order = Spree::Order.new(customer: spree_customers(:jane))

      expect(Spree::Deprecation).to receive(:warn).with(/delivery_required\?/)
      expect(order).to receive(:delivery_step_required?)

      order.delivery_required?
    end

    it 'delegates #requires_ship_address? to #shipping_address_required? with a deprecation warning' do
      order = Spree::Order.new(customer: spree_customers(:jane))

      expect(Spree::Deprecation).to receive(:warn).with(/requires_ship_address\?/)
      expect(order).to receive(:shipping_address_required?)

      order.requires_ship_address?
    end
  end

  describe 'legacy checkout-step bridges' do
    # Checkout steps moved to Spree::Cart in 6.0. These warn instead of
    # raising NoMethodError, and report a checkout that is already finished.
    let(:order) { spree_orders(:placed) }

    it 'reports the applicable steps from #checkout_steps with a deprecation warning' do
      expect(Spree::Deprecation).to receive(:warn).with(/checkout_steps is deprecated/)

      expect(order.checkout_steps).to eq(%w[address delivery payment complete])
    end

    it "reports 'complete' from #current_checkout_step with a deprecation warning" do
      expect(Spree::Deprecation).to receive(:warn).with(/current_checkout_step/)

      expect(order.current_checkout_step).to eq('complete')
    end

    it "excludes 'complete' from #final_checkout_step with a deprecation warning" do
      expect(Spree::Deprecation).to receive(:warn).with(/final_checkout_step/)

      expect(order.final_checkout_step).to eq('payment')
    end

    it "treats every step bar 'complete' as done in #completed_checkout_steps with a deprecation warning" do
      expect(Spree::Deprecation).to receive(:warn).with(/completed_checkout_steps/)

      expect(order.completed_checkout_steps).to eq(%w[address delivery payment])
    end

    describe '#has_checkout_step?' do
      it 'answers for an applicable step with a deprecation warning' do
        expect(Spree::Deprecation).to receive(:warn).with(/has_checkout_step\?/)

        expect(order.has_checkout_step?('payment')).to be(true)
      end

      it 'answers false for a step this order never had' do
        expect(Spree::Deprecation).to receive(:warn).with(/has_checkout_step\?/)

        expect(order.has_checkout_step?('confirm')).to be(false)
      end

      it 'answers false for a blank step' do
        expect(Spree::Deprecation).to receive(:warn).with(/has_checkout_step\?/)

        expect(order.has_checkout_step?(nil)).to be(false)
      end
    end

    describe '#checkout_step_index' do
      it 'reports the position with a deprecation warning' do
        expect(Spree::Deprecation).to receive(:warn).with(/checkout_step_index/)

        expect(order.checkout_step_index('delivery')).to eq(1)
      end

      it 'reports 0 for an unknown step, as the cart does' do
        expect(Spree::Deprecation).to receive(:warn).with(/checkout_step_index/)

        expect(order.checkout_step_index('nope')).to eq(0)
      end
    end
  end

  describe 'legacy proposal-rebuild bridges' do
    it 'delegates #create_proposed_fulfillments to #rebuild_fulfillments! with a deprecation warning' do
      order = spree_orders(:other_empty)

      expect(Spree::Deprecation).to receive(:warn).with(/create_proposed_fulfillments/)
      expect(order).to receive(:rebuild_fulfillments!)

      order.create_proposed_fulfillments
    end

    it 'delegates #create_proposed_shipments to #rebuild_fulfillments! with a deprecation warning' do
      order = spree_orders(:other_empty)

      expect(Spree::Deprecation).to receive(:warn).with(/create_proposed_shipments/)
      expect(order).to receive(:rebuild_fulfillments!)

      order.create_proposed_shipments
    end
  end

  describe '#fully_fulfilled?' do
    subject { order.fully_fulfilled? }

    let!(:shipments) { Array.new(2) { create_fulfillment } }
    let(:order) { spree_orders(:other_empty) }

    before { shipments[0].update!(status: 'fulfilled') }

    context 'when all order shipments were shipped' do
      before { shipments[1].update!(status: 'fulfilled') }

      it { expect(subject).to eq(true) }
    end

    context 'when not all order shipments were shipped' do
      it { expect(subject).to eq(false) }
    end

    it 'is still answered by the deprecated fully_shipped?' do
      expect(Spree::Deprecation).to receive(:warn).with(/fully_shipped\? is deprecated/)
      expect(order.fully_shipped?).to eq(false)
    end
  end

  describe '#total_weight' do
    subject { order.total_weight }

    let!(:line_items) { Array.new(2) { Spree::LineItem.create!(variant: spree_variants(:shirt), price: 10, order: order, quantity: 2) } }
    let(:order) { spree_orders(:other_empty) }

    before do
      line_items.each do |line_item|
        line_item.variant.weight = 10
        line_item.variant.save!
      end
    end

    it { expect(subject).to eq(40) }
  end

  describe '#partially_refunded?' do
    subject { order.partially_refunded? }

    context 'when orders has refunds' do
      let!(:order) { spree_orders(:ready_to_ship) }
      let!(:refund) do
        Spree::Refund.create!(
          transaction_id: 'refund-5',
          reason: Spree::RefundReason.create!(name: 'Goodwill 5'),
          status: 'completed',
          amount: amount,
          payment: order.payments.first
        )
      end

      let!(:credit_card_payment_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 4') }
      let!(:store_credit) do
        Spree::StoreCredit.create!(
          currency: 'USD',
          created_by: spree_admin_users(:admin),
          customer: order.customer,
          amount: 15
        )
      end

      before do
        order.update_column(:total, 110)
        order.update_column(:additional_tax_total, 10)
        order.update_column(:payment_total, 95)

        order.payments.first.update_column(:amount, 95)

        pay_with_store_credit(amount: 15)
      end

      context 'when sum of refunds is less than max amount which could be refunded' do
        let(:amount) { 50 }

        it 'returns true' do
          expect(subject).to be true
        end
      end

      context 'when the only refund is still waiting on the provider' do
        let(:amount) { 50 }

        before { refund.update_column(:status, 'requested') }

        it 'returns false, since nothing has been given back yet' do
          expect(order.reload.partially_refunded?).to be false
        end
      end

      context 'when sum of refunds is equal to max amount which could be refunded' do
        let(:amount) { 85 }

        it 'returns false' do
          expect(subject).to be false
        end
      end

      context 'when sum of refunds is greater than max amount which could be refunded' do
        let(:amount) { 90 }

        it 'returns false' do
          expect(subject).to be false
        end
      end

      context 'when payment is void' do
        let(:amount) { 70 }

        before { order.update_column(:payment_state, 'void') }

        it 'returns false' do
          expect(subject).to be(false)
        end
      end

      context 'when payment is failed' do
        let(:amount) { 70 }

        before { order.update_column(:payment_state, 'failed') }

        it 'returns false' do
          expect(subject).to be(false)
        end
      end
    end

    context 'when order does not have refunds' do
      let(:order) { spree_orders(:other_empty) }

      it 'returns false' do
        expect(subject).to be false
      end
    end
  end

  describe '#order_refunded?' do
    subject { order.order_refunded? }

    context 'when orders has refunds' do
      let!(:order) { spree_orders(:ready_to_ship) }
      let!(:refund) do
        Spree::Refund.create!(
          transaction_id: 'refund-6',
          reason: Spree::RefundReason.create!(name: 'Goodwill 6'),
          status: 'completed',
          amount: amount,
          payment: order.payments.first
        )
      end

      let!(:credit_card_payment_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 5') }
      let!(:store_credit) do
        Spree::StoreCredit.create!(
          currency: 'USD',
          created_by: spree_admin_users(:admin),
          customer: order.customer,
          amount: 15
        )
      end

      before do
        order.update_column(:total, 110)
        order.update_column(:additional_tax_total, 10)
        order.update_column(:payment_total, 95)

        order.payments.first.update_column(:amount, 95)

        pay_with_store_credit(amount: 15)
      end

      context 'when sum of refunds is less than max amount which could be refunded' do
        let(:amount) { 50 }

        it 'returns false' do
          expect(subject).to be(false)
        end
      end

      context 'when sum of refunds is equal to max amount which could be refunded' do
        let(:amount) { 85 }

        it 'returns true' do
          expect(subject).to be(true)
        end
      end

      context 'when payment is void' do
        let(:amount) { 85 }

        before { order.update_columns(status: 'canceled', canceled_at: Time.current) }

        it 'returns true' do
          expect(subject).to be(true)
        end
      end
    end

    context 'when order does not have refunds' do
      let(:order) { spree_orders(:draft) }

      context 'when order is fully paid by store credit' do
        before do
          pay_with_store_credit(amount: order.total)
        end

        it 'returns false' do
          expect(subject).to be(false)
        end
      end

      it 'returns false' do
        expect(subject).to be(false)
      end
    end
  end

  describe '#payment_method' do
    subject { order.payment_method }

    let(:order) { spree_orders(:other_empty).tap { |order| order.update!(total: 100) } }
    let(:payment_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 6') }

    before do
      Spree::Payment.create!(
        source: spree_credit_cards(:ready_to_ship),
        amount: 45.75,
        response_code: 'BGS-5',
        order: order,
        payment_method: payment_method
      )
    end

    it 'returns the payment method' do
      expect(subject).to eq(payment_method)
    end
  end

  describe '#payment_source' do
    subject { order.payment_source }

    let(:order) { spree_orders(:other_empty).tap { |order| order.update!(total: 100) } }
    let(:payment_source) do
      Spree::CreditCard.create!(
        payment_method: spree_payment_methods(:credit_card),
        name: 'Spree Commerce',
        number: '4111111111111111',
        month: 12,
        year: 1.year.from_now.year,
        verification_value: 123,
        cc_type: 'visa'
      )
    end

    before do
      Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        amount: 45.75,
        response_code: 'BGS-6',
        order: order,
        source: payment_source
      )
    end

    it 'returns the payment source' do
      expect(subject).to eq(payment_source)
    end
  end

  describe '#backordered_variants' do
    subject { order.backordered_variants }

    let(:order) { spree_orders(:other_empty) }
    let(:variant) { spree_variants(:shirt) }
    let(:variant_2) { spree_variants(:cap) }
    let(:variant_3) { spree_variants(:belt).tap { |variant| variant.update!(track_inventory: false) } }

    before do
      Spree::LineItem.create!(price: 10, order: order, variant: variant, quantity: 1)
      variant.stock_levels.first.update(count_on_hand: 0, backorderable: true)

      Spree::LineItem.create!(price: 10, order: order, variant: variant_2, quantity: 1)
      variant_2.stock_levels.first.update(count_on_hand: 1, backorderable: true)

      Spree::LineItem.create!(price: 10, order: order, variant: variant_3, quantity: 1)
      variant_3.stock_levels.first.update(count_on_hand: 0, backorderable: true)
    end

    it 'returns the backordered variants' do
      expect(subject).to eq([variant])
    end
  end

  describe '#line_items_without_delivery_rates' do
    subject { order.line_items_without_delivery_rates }

    let(:order) { spree_orders(:draft) }
    let(:shipment) { order.fulfillments.first }
    let(:line_item) { order.line_items.first }

    context 'when order has no shipments' do
      it 'returns an empty array' do
        expect(subject).to eq([])
      end
    end

    context 'when order has shipments with no shipping rates' do
      before do
        shipment.shipping_rates.delete_all
      end

      it 'returns the line items without shipping rates' do
        expect(subject).to eq([line_item])
      end

      it 'is still answered by the deprecated line_items_without_shipping_rates' do
        expect(Spree::Deprecation).to receive(:warn).with(/line_items_without_shipping_rates is deprecated/)
        expect(order.line_items_without_shipping_rates).to eq([line_item])
      end
    end

    context 'when order has shipments with shipping rates' do
      let!(:shipping_rate) do
        Spree::DeliveryRate.create!(
          delivery_method: Spree::DeliveryMethod.create!(name: 'UPS Ground 3',
                                                         calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)),
          fulfillment: spree_fulfillments(:empty_parcel),
          cost: BigDecimal(10),
          shipment: shipment
        )
      end

      it 'returns an empty array' do
        expect(subject).to eq([])
      end
    end
  end

  describe '#ensure_available_delivery_rates' do
    subject { order.send(:ensure_available_delivery_rates) }

    let(:order) { spree_orders(:draft) }
    let(:line_item) { order.line_items.first }
    let(:shipment) { order.fulfillments.first }

    context 'when order has no shipments' do
      before do
        order.fulfillments.delete_all
      end

      it 'returns false and adds an error to the order' do
        expect(subject).to be false
        expect(order.errors.full_messages).to include(I18n.t('spree.items_cannot_be_shipped'))
      end
    end

    context 'when order has shipments with no shipping rates' do
      before do
        shipment.shipping_rates.delete_all
      end

      it 'returns false and adds an error to the order' do
        expect(subject).to be false
        expect(order.errors.full_messages).to include(I18n.t('spree.products_cannot_be_shipped', product_names: line_item.name))
      end

      it 'deletes all the shipments' do
        expect { subject }.to change(order.shipments, :count).to(0)
      end

      # The list is derived from fulfillments, and this method destroys them —
      # so it must be read fresh, never from a value cached across the destroy.
      it 'reports no undeliverable line items once the fulfillments are gone' do
        expect(order.line_items_without_delivery_rates).to be_present
        subject
        expect(order.line_items_without_delivery_rates).to be_empty
      end
    end

    context 'when order has shipments with shipping rates' do
      let!(:shipping_rate) do
        Spree::DeliveryRate.create!(
          delivery_method: Spree::DeliveryMethod.create!(name: 'UPS Ground 4',
                                                         calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)),
          fulfillment: spree_fulfillments(:empty_parcel),
          cost: BigDecimal(10),
          shipment: shipment
        )
      end

      it 'returns nil and does not add an error to the order' do
        expect(subject).to be_nil
        expect(order.errors.full_messages).to be_empty
      end
    end
  end

  describe '#to_csv' do
    subject { order.to_csv }

    context 'when order has no line items' do
      let(:order) { spree_orders(:other_empty) }

      it 'returns no csv lines' do
        expect(subject).to eq([])
      end
    end

    context 'when order has line items' do
      let(:order) { spree_orders(:draft_pair) }

      it 'returns a csv line per line item' do
        expect(subject.size).to eq(2)
        expect(subject).to all(include(order.number))
        expect(subject.flatten).to include(*order.line_items.map(&:sku))
      end
    end
  end

  context 'quick checkout' do
    let(:digital_product) do
      Spree::Product.create!(
        name: 'Ebook 1',
        sku: 'EBOOK-1',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        track_inventory: false,
        delivery_profile: Spree::DeliveryProfiles::Digital.find_or_create_by!(store: @default_store, name: 'Digital')
      )
    end
    let(:digital_variant) do
      Spree::Variant.create!(
        sku: 'SKU-1',
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: digital_product,
        digitals: [Spree::DigitalAsset.create!(attachment: attachable_fixture('thinking-cat.jpg'), variant: spree_variants(:shirt))]
      )
    end
    let(:digital_line_item) { Spree::LineItem.create!(price: 10, variant: digital_variant, quantity: 1, order: order) }
    let(:physical_line_item) { Spree::LineItem.create!(price: 10, quantity: 1, order: order, variant: spree_variants(:cap)) }
    let(:order) { spree_orders(:other_empty) }

    describe '#quick_checkout?' do
      it 'returns false if the order has no shipping address' do
        expect(order.quick_checkout?).to be false
      end

      it 'returns false if the order has a shipping address but it is not a quick checkout address' do
        order.shipping_address = spree_addresses(:home)
        expect(order.quick_checkout?).to be false
      end

      it 'returns true if the order has a quick checkout shipping address' do
        order.shipping_address = Spree::Address.create!(
          first_name: 'John',
          last_name: 'Doe',
          address1: '12 Lovely Street',
          city: 'New York',
          country_code: 'US',
          state_code: 'NY',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199',
          quick_checkout: true
        )
        expect(order.quick_checkout?).to be true
      end
    end

    describe '#quick_checkout_available?' do
      it 'returns true if the order is fully digital' do
        digital_line_item
        order.recalculate_totals!

        expect(order.quick_checkout_available?).to be true
      end

      it 'returns true if the order has no digital products at all' do
        physical_line_item
        order.recalculate_totals!

        expect(order.quick_checkout_available?).to be true
      end

      it 'returns false if the order has physical products and some digital products' do
        physical_line_item
        digital_line_item
        order.recalculate_totals!

        expect(order.quick_checkout_available?).to be false
      end

      it 'returns false if order has many shipments' do
        physical_line_item
        digital_line_item
        order.recalculate_totals!
        order.rebuild_fulfillments!

        expect(order.shipments.count).to eq(2)

        expect(order.quick_checkout_available?).to be false
      end

      it 'returns false if order does not require payment' do
        physical_line_item.update(price: 0)
        order.recalculate_totals!

        expect(order.total).to eq(0)
        expect(order.payment_required?).to be false

        expect(order.quick_checkout_available?).to be false
      end
    end

    describe '#quick_checkout_require_address?' do
      let(:order) { spree_orders(:draft) }

      it 'returns true if the order is not digital and delivery is required' do
        expect(order.quick_checkout_require_address?).to be true
      end

      it 'returns false if the order is digital' do
        digital_order = spree_orders(:third_empty)
        Spree::LineItem.create!(price: 10, variant: digital_variant, quantity: 1, order: digital_order)
        digital_order.recalculate_totals!

        expect(digital_order.reload.quick_checkout_require_address?).to be false
      end

      it 'returns false when every selected delivery method is address-free' do
        pickup_method = instance_double(Spree::DeliveryMethod, requires_address?: false)
        pickup_fulfillment = instance_double(Spree::Fulfillment, delivery_method: pickup_method, canceled?: false)
        allow(order).to receive(:fulfillments).and_return([pickup_fulfillment])

        expect(order.quick_checkout_require_address?).to be false
      end
    end
  end

  describe '#warnings' do
    it 'defaults to empty array' do
      expect(order.warnings).to eq([])
    end

    it 'is a transient attribute (not persisted)' do
      order.warnings = [{ code: 'test', message: 'test' }]
      order.save!
      expect(order.reload.warnings).to eq([])
    end
  end

  describe '#remove_out_of_stock_items!' do
    let(:order) { spree_orders(:unpacked).tap { |order| order.update!(customer: user) } }

    before { allow(Spree::Deprecation).to receive(:warn) }

    context 'when all items are in stock' do
      it 'does not remove any items' do
        expect { order.remove_out_of_stock_items! }.not_to change { order.line_items.count }
        expect(Spree::Deprecation).to have_received(:warn).with(/remove_out_of_stock_items! is deprecated/)
      end

      it 'sets warnings to empty array' do
        order.remove_out_of_stock_items!
        expect(order.warnings).to eq([])
      end
    end

    context 'when an item is out of stock' do
      before do
        order.line_items.first.variant.stock_levels.update_all(count_on_hand: 0, backorderable: false)
      end

      it 'removes the out of stock item' do
        expect { order.remove_out_of_stock_items! }.to change { order.reload.line_items.count }.by(-1)
      end

      it 'populates warnings with structured data' do
        order.remove_out_of_stock_items!
        expect(order.warnings.length).to eq(1)
        expect(order.warnings.first[:code]).to eq('line_item_removed')
        expect(order.warnings.first[:message]).to be_present
        expect(order.warnings.first[:variant_id]).to start_with('variant_')
        expect(order.warnings.first[:line_item_id]).to start_with('li_')
      end
    end

    context 'when a product is discontinued' do
      before do
        order.line_items.first.product.update_columns(status: 'discontinued')
      end

      it 'removes the item and populates warnings' do
        order.remove_out_of_stock_items!
        expect(order.warnings.length).to eq(1)
        expect(order.warnings.first[:code]).to eq('line_item_removed')
      end
    end

    context 'when cart is empty' do
      let(:order) { spree_orders(:other_empty).tap { |order| order.update!(customer: user) } }

      it 'does nothing' do
        order.remove_out_of_stock_items!
        expect(order.warnings).to eq([])
      end
    end
  end
end
