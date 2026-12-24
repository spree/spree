require 'spec_helper'

RSpec.describe Spree::OrderStatusSubscriber do
  use_record_fixtures

  let(:order) { spree_orders(:placed) }

  def refund_as_store_credit
    Spree::StoreCredit.create!(
      currency: 'USD',
      created_by: spree_admin_users(:admin),
      refunded_order: order,
      store: order.store,
      customer: order.customer,
      amount: order.total
    )
  end

  it 'subscribes to every status-bearing record family' do
    expect(described_class.subscription_patterns).to include(
      'payment.completed', 'payment.voided', 'refund.created',
      'store_credit.created', 'store_credit.updated', 'store_credit.deleted',
      'fulfillment.updated', 'return.received'
    )
  end

  it 'recomputes the order once a refund completes, and not while it is requested' do
    payment = Spree::Payment.create!(
      payment_method: spree_payment_methods(:credit_card),
      source: spree_credit_cards(:ready_to_ship),
      response_code: 'BGS-1',
      order: order,
      cart: nil,
      amount: order.total,
      status: 'completed'
    )
    order.update_statuses!
    refund = Spree::Refund.create!(
      transaction_id: 'refund-1',
      reason: Spree::RefundReason.create!(name: 'Goodwill 1'),
      status: 'requested',
      payment: payment,
      amount: order.total
    )

    created = Spree::Event.new(name: 'refund.created', payload: { 'id' => refund.prefixed_id }, store_id: order.store_id)
    described_class.new.handle(created)
    expect(order.reload.payment_status).to eq('paid')

    refund.update_columns(status: 'completed')
    refunded = Spree::Event.new(name: 'payment.refunded', payload: { 'id' => payment.prefixed_id }, store_id: order.store_id)
    described_class.new.handle(refunded)

    expect(order.reload.payment_status).to eq('refunded')
  end

  # Credit issued as a refund is the other half of what an order gave back,
  # and nothing else announces it — a claim settled this way writes no refund.
  it 'recomputes the owning order statuses when a refund is issued as store credit' do
    Spree::Payment.create!(
      payment_method: spree_payment_methods(:credit_card),
      source: spree_credit_cards(:ready_to_ship),
      response_code: 'BGS-2',
      order: order,
      cart: nil,
      amount: order.total,
      status: 'completed'
    )
    credit = refund_as_store_credit
    order.update_columns(payment_status: 'paid')

    event = Spree::Event.new(name: 'store_credit.created', payload: { 'id' => credit.prefixed_id }, store_id: order.store_id)
    described_class.new.handle(event)

    expect(order.reload.payment_status).to eq('refunded')
  end

  it 'ignores store credit that settles no order' do
    Spree::Payment.create!(
      payment_method: spree_payment_methods(:credit_card),
      source: spree_credit_cards(:ready_to_ship),
      response_code: 'BGS-3',
      order: order,
      cart: nil,
      amount: order.total,
      status: 'completed'
    )
    order.update_statuses!
    credit = Spree::StoreCredit.create!(
      currency: 'USD',
      created_by: spree_admin_users(:admin),
      store: @default_store,
      customer: order.customer,
      amount: order.total
    )

    event = Spree::Event.new(name: 'store_credit.created', payload: { 'id' => credit.prefixed_id }, store_id: credit.store_id)

    expect { described_class.new.handle(event) }.not_to change { order.reload.payment_status }.from('paid')
  end

  # Amending or withdrawing a credit changes what the order gave back just as
  # issuing it did, and neither writes a refund row to announce it.
  it 'recomputes when a refund credit is amended' do
    Spree::Payment.create!(
      payment_method: spree_payment_methods(:credit_card),
      source: spree_credit_cards(:ready_to_ship),
      response_code: 'BGS-4',
      order: order,
      cart: nil,
      amount: order.total,
      status: 'completed'
    )
    credit = refund_as_store_credit
    credit.update!(amount: 1)
    order.update_columns(payment_status: 'refunded')

    event = Spree::Event.new(name: 'store_credit.updated', payload: { 'id' => credit.prefixed_id }, store_id: order.store_id)
    described_class.new.handle(event)

    expect(order.reload.payment_status).to eq('partially_refunded')
  end

  it 'recomputes when a refund credit is withdrawn' do
    Spree::Payment.create!(
      payment_method: spree_payment_methods(:credit_card),
      source: spree_credit_cards(:ready_to_ship),
      response_code: 'BGS-5',
      order: order,
      cart: nil,
      amount: order.total,
      status: 'completed'
    )
    credit = refund_as_store_credit
    credit.destroy
    order.update_columns(payment_status: 'refunded')

    event = Spree::Event.new(name: 'store_credit.deleted', payload: { 'id' => credit.prefixed_id }, store_id: order.store_id)
    described_class.new.handle(event)

    expect(order.reload.payment_status).to eq('paid')
  end

  it 'recomputes the owning order statuses when a return is received' do
    item = order.fulfillment_items.first
    return_record = Spree::Return.create!(
      order: order,
      store: order.store,
      stock_location: spree_stock_locations(:warehouse),
      status: 'approved',
      approved_at: Time.current,
      return_line_items: [Spree::ReturnLineItem.new(fulfillment_item: item, line_item: item.line_item, variant: item.variant, quantity: 1)]
    )
    Spree::Returns::Receive.call(return_record: return_record)
    order.update_columns(fulfillment_status: nil)

    event = Spree::Event.new(name: 'return.received', payload: { 'id' => return_record.prefixed_id }, store_id: order.store_id)
    described_class.new.handle(event)

    expect(order.reload.fulfillment_status).to be_present
  end

  it 'recomputes the owning order statuses through the single writer' do
    payment = Spree::Payment.create!(
      payment_method: spree_payment_methods(:credit_card),
      source: spree_credit_cards(:ready_to_ship),
      response_code: 'BGS-6',
      order: order,
      cart: nil,
      amount: order.total,
      status: 'completed'
    )
    order.update_columns(payment_status: nil)

    event = Spree::Event.new(name: 'payment.completed', payload: { 'id' => payment.prefixed_id }, store_id: order.store_id)
    described_class.new.handle(event)

    expect(order.reload.payment_status).to be_present
  end

  it 'skips cart-owned records' do
    cart = spree_carts(:filled)
    payment = Spree::Payment.create!(
      payment_method: spree_payment_methods(:credit_card),
      source: spree_credit_cards(:ready_to_ship),
      response_code: 'BGS-7',
      order: nil,
      cart: cart,
      amount: 10
    )

    event = Spree::Event.new(name: 'payment.created', payload: { 'id' => payment.prefixed_id }, store_id: cart.store_id)

    expect { described_class.new.handle(event) }.not_to raise_error
  end

  # End to end through the event bus, not by calling handle() by hand: the
  # admin capture endpoint drives the payment machine directly, so the
  # after_transition publish is the only thing keeping the order's rollup
  # fresh — this is the wire that broke when a draft's payment settled but
  # the order kept saying none.
  it 'rolls the order up when a payment is captured through the machine', events: true do
    order = spree_orders(:draft)
    order.update_columns(status: 'draft', completed_at: nil)
    payment = Spree::Payment.create!(
      payment_method: spree_payment_methods(:credit_card),
      source: spree_credit_cards(:ready_to_ship),
      response_code: 'BGS-8',
      order: order,
      cart: nil,
      amount: order.total,
      status: 'pending'
    )
    order.update_columns(payment_status: 'none')

    Spree.payment_capture_workflow.call(payment: payment)

    expect(order.reload.payment_status).to eq('paid')
  end

  # The order used to be updated from two places at once — an after_save
  # callback on Payment and these events — so one capture recomputed it four
  # times. The whole duplication was invisible because events are disabled in
  # the test environment by default; these run with them on.
  describe 'recomputation count', events: true do
    let(:order) { spree_orders(:ready_to_ship) }

    def count_recomputes
      count = 0
      allow_any_instance_of(Spree::Order).to receive(:update_statuses!).and_wrap_original do |method, *args|
        count += 1
        method.call(*args)
      end
      yield
      count
    end

    # Two, not three: payment.captured is skipped as the companion of
    # payment.completed. The remaining pair (completed + the save's own
    # updated) is deliberate — see the subscriber's comment.
    it 'recomputes twice for a capture rather than once per published event' do
      payment = order.payments.first
      payment.update_columns(status: 'pending')

      count = count_recomputes { Spree.payment_capture_workflow.call(payment: payment) }

      expect(count).to eq(2)
      expect(order.reload.payment_status).to eq('paid')
    end

    it 'counts each settlement when two payments settle in one request' do
      cart_order = spree_orders(:draft)
      cart_order.update_columns(total: 100, item_total: 100)
      method = Spree::PaymentMethod::Check.create!(name: 'Check 1', store: @default_store)
      first = Spree::Payment.create!(
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-9',
        order: cart_order,
        payment_method: method,
        amount: 60,
        status: 'pending'
      )
      second = Spree::Payment.create!(
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-10',
        order: cart_order,
        payment_method: method,
        amount: 40,
        status: 'pending'
      )

      first.complete!
      second.complete!

      expect(cart_order.reload.payment_total).to eq(100)
    end
  end
end
