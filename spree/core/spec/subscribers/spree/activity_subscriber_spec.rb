require 'spec_helper'

RSpec.describe Spree::ActivitySubscriber, events: true do
  use_record_fixtures

  let(:store) { @default_store }
  let(:order) { spree_orders(:placed_pair) }
  let(:line_item) { order.line_items.first }
  let(:admin) { spree_admin_users(:admin) }

  def publish(record, name)
    record.publish_event(name)
  end

  def return_for(order, **attributes)
    item = order.fulfillment_items.first
    Spree::Return.create!(
      order: order,
      store: store,
      stock_location: item.fulfillment.stock_location,
      return_line_items: [Spree::ReturnLineItem.new(fulfillment_item: item, line_item: item.line_item, variant: item.variant, quantity: 1)],
      **attributes
    )
  end

  def invoice_for(**owner)
    Spree::Invoice.create!(
      store: store,
      issuer: Spree::BusinessEntity.create!(
        name: 'Acme Trading GmbH',
        address: Spree::Address.new(address1: '1 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
        store: store
      ),
      kind: 'invoice',
      source: 'uploaded',
      number: 'INV-1',
      issued_on: Date.current,
      currency: 'USD',
      total: 100,
      net_total: 81.30,
      tax_total: 18.70,
      file: { io: StringIO.new("%PDF-1.4\n%invoice\n%%EOF\n"), filename: 'invoice.pdf', content_type: 'application/pdf' },
      **owner
    )
  end

  it 'records a step with who did it' do
    Spree::Current.actor = admin
    publish(order, 'order.approved')

    activity = order.activities.sole
    expect(activity).to have_attributes(kind: 'order.approved', category: 'order', actor: admin)
  end

  it 'records a step nobody signed in for without an actor' do
    publish(order, 'order.placed')

    expect(order.activities.sole).to have_attributes(kind: 'order.placed', actor: nil)
    expect(order.activities.sole.details).to include('total' => Spree::Money::Rounding.format(order.total, order.currency))
  end

  it 'ignores events it has no kind for' do
    publish(order, 'order.updated')

    expect(order.activities).to be_empty
  end

  it 'records on placement the payments checkout settled before the order had a timeline' do
    payment = Spree::Payment.create!(
      payment_method: spree_payment_methods(:credit_card),
      source: spree_credit_cards(:ready_to_ship),
      response_code: 'BGS-1',
      order: order,
      cart: nil,
      amount: order.total,
      status: 'completed'
    )
    Spree::Payment.create!(
      payment_method: spree_payment_methods(:credit_card),
      source: spree_credit_cards(:ready_to_ship),
      response_code: 'BGS-2',
      order: order,
      cart: nil,
      amount: 1,
      status: 'pending'
    )
    publish(order, 'order.placed')

    expect(order.activities.reload.map(&:kind)).to contain_exactly('order.placed', 'payment.completed')
    expect(order.activities.find_by(kind: 'payment.completed')).to have_attributes(category: 'payments')
    expect(order.activities.find_by(kind: 'payment.completed').details).to include('payment_id' => payment.prefixed_id)
  end

  it 'records once a payment captured after placement and before the order is announced' do
    payment = Spree::Payment.create!(
      payment_method: spree_payment_methods(:credit_card),
      source: spree_credit_cards(:ready_to_ship),
      response_code: 'BGS-3',
      order: order,
      cart: nil,
      amount: order.total,
      status: 'completed'
    )
    publish(payment, 'payment.completed')
    publish(order, 'order.placed')

    expect(order.activities.reload.map(&:kind)).to contain_exactly('payment.completed', 'order.placed')
  end

  it 'records a split checkout’s payment on each order, for that order’s share' do
    group = Spree::OrderGroup.create!(customer: spree_customers(:jane), currency: 'USD', email: 'buyer@example.com', store: store)
    other = spree_orders(:placed)
    [order, other].each { |placed| placed.update_columns(order_group_id: group.id) }
    payment = Spree::Payment.create!(
      payment_method: spree_payment_methods(:credit_card),
      source: spree_credit_cards(:ready_to_ship),
      response_code: 'BGS-4',
      order: nil,
      cart: nil,
      order_group: group,
      amount: 30,
      status: 'completed'
    )
    Spree::PaymentSplit.create!(
      currency: 'USD',
      authorized_amount: 10,
      refunded_amount: 0,
      payment: payment,
      order: order,
      captured_amount: 10
    )
    Spree::PaymentSplit.create!(
      currency: 'USD',
      authorized_amount: 10,
      refunded_amount: 0,
      payment: payment,
      order: other,
      captured_amount: 20
    )
    publish(payment, 'payment.completed')

    expect(order.activities.sole.details['amount']).to eq(Spree::Money::Rounding.format(10, order.currency))
    expect(other.activities.sole.details['amount']).to eq(Spree::Money::Rounding.format(20, other.currency))
  end

  it 'writes the entry without an actor whose class is not registered' do
    Spree::Current.actor = admin
    allow(Spree).to receive(:actor_classes).and_return(['Spree::ApiKey'])
    publish(order, 'order.approved')

    expect(order.activities.sole.actor).to be_nil
  end

  it 'records a settled payment with its method and amount' do
    payment = Spree::Payment.create!(
      payment_method: spree_payment_methods(:credit_card),
      source: spree_credit_cards(:ready_to_ship),
      order: order,
      cart: nil,
      amount: order.total,
      response_code: 'ch_3Pq'
    )
    publish(payment, 'payment.completed')

    expect(order.activities.sole).to have_attributes(kind: 'payment.completed', category: 'payments')
    expect(order.activities.sole.details).to include('payment_id' => payment.prefixed_id, 'transaction_id' => 'ch_3Pq',
                                                     'amount' => Spree::Money::Rounding.format(payment.amount, order.currency))
  end

  it 'records a refund once the money went back, with the refund’s own reference' do
    payment = Spree::Payment.create!(
      payment_method: spree_payment_methods(:credit_card),
      source: spree_credit_cards(:ready_to_ship),
      order: order,
      cart: nil,
      amount: order.total,
      status: 'completed',
      response_code: 'ch_3Pq'
    )
    refund = Spree::Refund.create!(
      reason: Spree::RefundReason.create!(name: 'Goodwill 1'),
      status: 'completed',
      payment: payment,
      amount: 5,
      transaction_id: 're_9Xy'
    )
    publish(refund, 'refund.created')
    payment.publish_event('payment.refunded', nil, refund_id: refund.prefixed_id)

    expect(order.activities.reload.map(&:kind)).to eq(['payment.refunded'])
    expect(order.activities.sole.details).to include('refund_id' => refund.prefixed_id, 'transaction_id' => 're_9Xy',
                                                     'amount' => Spree::Money::Rounding.format(5, order.currency))
  end

  it 'records a shipment with its tracking number and where to follow it' do
    fulfillment = order.fulfillments.first
    fulfillment.primary_delivery.update!(tracking_number: '1Z999AA10123456784', tracking_url: 'https://track.example.com/1Z999AA10123456784')
    publish(fulfillment.reload, 'fulfillment.fulfilled')

    expect(order.activities.sole.details).to include(
      'tracking' => '1Z999AA10123456784', 'tracking_url' => 'https://track.example.com/1Z999AA10123456784'
    )
  end

  it 'records nothing for a change discarded before it was submitted' do
    change = Spree::OrderChanges::Begin.call(order: order).value
    Spree::OrderChanges::Cancel.call(order_change: change)

    expect(order.activities.reload).to be_empty
  end

  it 'keeps the step’s transaction usable when a builder’s query fails' do
    Spree.activity_kinds.register('order.approved', category: 'order') do
      ActiveRecord::Base.connection.execute('SELECT * FROM no_such_table')
    end
    allow(Rails.error).to receive(:report)

    ApplicationRecord.transaction do
      publish(order, 'order.approved')
      expect { order.reload }.not_to raise_error
    end
  ensure
    Spree.instance_variable_set(:@activity_kinds, nil)
  end

  it 'records a change applied in one call once, as confirmed' do
    Spree::Current.actor = admin
    change = Spree::OrderChanges::Apply.call(order: order, requested_by: admin,
                                             actions: [{ kind: 'update_item', line_item: line_item, quantity: 2 }]).value

    expect(order.activities.reload.map(&:kind)).to eq(['order_change.confirmed'])
    expect(order.activities.sole).to have_attributes(order_change: change, actor: admin)
  end

  it 'records a change that waited, then its confirmation' do
    change = Spree::OrderChanges::Apply.call(order: order, confirm: false,
                                             actions: [{ kind: 'update_item', line_item: line_item, quantity: 2 }]).value
    Spree::OrderChanges::Confirm.call(order_change: change)

    expect(order.activities.reload.map(&:kind)).to eq(%w[order_change.requested order_change.confirmed])
  end

  it 'nests a return’s restock under the return rather than recording the change' do
    return_record = return_for(order)
    change = Spree::OrderChanges::Apply.call(order: order, post_sale_record: return_record,
                                             actions: [{ kind: 'receive_item', variant: line_item.variant, quantity: 1 }]).value
    return_record.publish_event('return.received', nil, order_change_id: change.prefixed_id)

    expect(order.activities.reload.map(&:kind)).to eq(['return.received'])
    expect(order.activities.sole).to have_attributes(order_change: change, category: 'returns')
    expect(order.activities.sole.details).to include('number' => return_record.number)
  end

  it 'shows the restock a received return made on the return’s entry' do
    return_record = return_for(spree_orders(:shipped), status: 'approved', approved_at: Time.current)
    Spree::Returns::Receive.call(return_record: return_record)

    entry = return_record.order.activities.find_by!(kind: 'return.received')
    expect(entry.order_change).to eq(return_record.order_changes.sole)
    expect(entry.order_change.actions.map(&:kind)).to eq(['receive_item'])
  end

  it 'leaves nothing behind for a step that rolls back' do
    ApplicationRecord.transaction do
      publish(order, 'order.approved')
      raise ActiveRecord::Rollback
    end

    expect(order.activities.reload).to be_empty
  end

  it 'never fails the step when an entry cannot be written' do
    Spree.activity_kinds.register('order.approved', category: 'order') { raise 'broken builder' }
    allow(Rails.error).to receive(:report)

    expect { publish(order, 'order.approved') }.not_to raise_error
    expect(Rails.error).to have_received(:report).with(an_instance_of(RuntimeError), hash_including(source: 'spree.activities'))
  ensure
    Spree.instance_variable_set(:@activity_kinds, nil)
  end

  describe 'emails sent for an order' do
    it 'records each one under emails, naming the record it was about but never the address' do
      fulfillment = order.fulfillments.first
      return_record = return_for(order)
      invoice = invoice_for(order: order)
      %w[order.confirmation_sent order.cancellation_sent order.digital_links_sent].each { |name| publish(order, name) }
      %w[fulfillment.fulfilled_notification_sent fulfillment.delivered_notification_sent].each { |name| publish(fulfillment, name) }
      publish(return_record, 'return.refund_notification_sent')
      publish(invoice, 'invoice.sent')

      emails = order.activities.where(category: 'emails').order(:id)
      expect(emails.map(&:kind)).to eq(%w[order.confirmation_sent order.cancellation_sent order.digital_links_sent
                                          fulfillment.fulfilled_notification_sent fulfillment.delivered_notification_sent
                                          return.refund_notification_sent invoice.sent])
      expect(emails.first.details).to be_nil
      expect(emails.find_by(kind: 'fulfillment.delivered_notification_sent').details).
        to eq('fulfillment_id' => fulfillment.prefixed_id, 'number' => fulfillment.number)
      expect(emails.find_by(kind: 'return.refund_notification_sent').details).
        to eq('return_id' => return_record.prefixed_id, 'number' => return_record.number)
      expect(emails.find_by(kind: 'invoice.sent').details).to eq('invoice_id' => invoice.prefixed_id, 'number' => invoice.number)
      expect(emails.map(&:details).to_json).not_to include(order.email)
    end

    it 'marks a resend' do
      order.publish_event('order.confirmation_sent', nil, resend: true)

      expect(order.activities.sole.details).to eq('resend' => true)
    end

    it 'records a split checkout’s confirmation on each of its orders' do
      group = Spree::OrderGroup.create!(
        customer: spree_customers(:jane),
        currency: 'USD',
        email: 'buyer@example.com',
        store: store
      )
      other = spree_orders(:placed)
      [order, other].each { |placed| placed.update_columns(order_group_id: group.id) }
      publish(group, 'order_group.confirmation_sent')

      [order, other].each do |placed|
        expect(placed.activities.sole).to have_attributes(kind: 'order.confirmation_sent', category: 'emails')
      end
    end

    it 'records nothing for a seller’s commission invoice' do
      payout = Spree::SellerPayout.create!(
        seller: spree_sellers(:northwind),
        store: store,
        amount: 20,
        currency: 'USD',
        provider: Spree::PayoutProvider::System.provider_key,
        status: 'pending'
      )
      invoice = invoice_for(seller_payout: payout)

      expect { publish(invoice, 'invoice.sent') }.not_to change(Spree::Activity, :count)
    end
  end

  describe 'the customer’s timeline' do
    # Created with events on, unlike a fixture, so the timeline has its start.
    let!(:customer) { Spree.customer_class.create!(email: 'ada@example.com', password: 'secret123', first_name: 'Ada', last_name: 'Doe') }

    before { order.update!(customer: customer) }

    def store_credit_payment(source, amount)
      Spree::Payment.create!(
        payment_method: Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit', auto_capture: true, store: store),
        order: order,
        source: source,
        amount: amount,
        status: 'pending'
      )
    end

    it 'records when the customer was created' do
      expect(customer.activities.sole).to have_attributes(kind: 'user.created', category: 'customer')
    end

    it 'records an order they placed or canceled, naming it' do
      publish(order, 'order.placed')
      publish(order, 'order.canceled')

      expect(customer.activities.order(:id).map(&:kind)).to eq(%w[user.created order.placed order.canceled])
      expect(customer.activities.find_by(kind: 'order.placed').details).to include('order_id' => order.prefixed_id, 'number' => order.number,
                                                                                   'currency' => order.currency)
      expect(order.activities.map(&:kind)).to include('order.placed', 'order.canceled')
    end

    it 'records store credit issued to them' do
      credit = Spree::StoreCredit.create!(
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        customer: customer,
        amount: 25,
        store: store
      )
      publish(credit, 'store_credit.created')

      expect(customer.activities.find_by(kind: 'store_credit.created').details).to include('store_credit_id' => credit.prefixed_id,
                                                                                           'amount' => '25.00')
    end

    it 'records store credit removed from them' do
      credit = Spree::StoreCredit.create!(
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        customer: customer,
        amount: 25,
        store: store
      )
      credit.destroy!

      expect(customer.activities.find_by(kind: 'store_credit.deleted').details).to include('store_credit_id' => credit.prefixed_id,
                                                                                           'amount' => '25.00')
    end

    it 'records store credit spent on an order they placed, and given back when the payment is voided' do
      credit = Spree::StoreCredit.create!(
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        customer: customer,
        amount: 150,
        store: store
      )
      payment = store_credit_payment(credit, 15)
      publish(order, 'order.placed')
      Spree::Current.actor = admin
      publish(payment, 'payment.voided')

      used = customer.activities.find_by(kind: 'store_credit.used')
      expect(used).to have_attributes(category: 'store_credit')
      expect(used.details).to include('order_id' => order.prefixed_id, 'store_credit_id' => payment.source.prefixed_id, 'amount' => '15.00')
      expect(customer.activities.find_by(kind: 'store_credit.returned')).to have_attributes(category: 'store_credit', actor: admin)
    end

    it 'records a gift card given to them, spent and canceled, never showing its full code' do
      card = Spree::GiftCard.create!(customer: customer, amount: 50, currency: order.currency, store: store)
      drawn = Spree::StoreCredit.create!(
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        customer: customer,
        store: store,
        amount: 20,
        originator: card
      )
      order.update_columns(gift_card_id: card.id)
      store_credit_payment(drawn, 20)
      publish(order, 'order.placed')
      publish(card, 'gift_card.canceled')

      expect(customer.activities.where(category: 'gift_cards').order(:id).map(&:kind)).to eq(%w[gift_card.created gift_card.used gift_card.canceled])
      expect(customer.activities.find_by(kind: 'gift_card.used').details).
        to include('gift_card_id' => card.prefixed_id, 'code' => card.masked_code, 'number' => order.number, 'amount' => '20.00')
      expect(customer.activities.where(kind: %w[store_credit.created store_credit.used])).to be_empty
      expect(customer.activities.map(&:details).to_json).not_to include(card.display_code)
    end

    it 'records nothing on a customer for a guest order' do
      order.update_columns(customer_id: nil)

      expect { publish(order.reload, 'order.placed') }.
        not_to(change { Spree::Activity.where(subject_type: Spree.customer_class.polymorphic_name).count })
    end
  end

  it 'records nothing for a subject that has no timeline' do
    Spree.activity_kinds.register('order.approved', category: 'order') { { subject: order.store } }
    order
    expect { publish(order, 'order.approved') }.not_to change(Spree::Activity, :count)
  ensure
    Spree.instance_variable_set(:@activity_kinds, nil)
  end

  it 'records a kind an extension registers' do
    Spree.activity_kinds.register('order.resend_confirmation_email', category: 'emails') do |event|
      { subject: Spree::Order.find_by_prefix_id(event.payload['id']), details: { resent: true } }
    end
    publish(order, 'order.resend_confirmation_email')

    expect(order.activities.sole).to have_attributes(kind: 'order.resend_confirmation_email', category: 'emails')
  ensure
    Spree.instance_variable_set(:@activity_kinds, nil)
  end

  it 'never stores a customer’s name or email' do
    publish(order, 'order.placed')

    expect(order.activities.sole.details.to_json).not_to include(order.email)
  end
end
