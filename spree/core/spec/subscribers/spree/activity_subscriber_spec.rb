require 'spec_helper'

RSpec.describe Spree::ActivitySubscriber, events: true do
  let(:store) { @default_store }
  let(:order) { create(:completed_order_with_totals, store: store, line_items_count: 2) }
  let(:line_item) { order.line_items.first }
  let(:admin) { create(:admin_user) }

  def publish(record, name)
    record.publish_event(name)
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
    payment = create(:payment, order: order, cart: nil, amount: order.total, status: 'completed')
    create(:payment, order: order, cart: nil, amount: 1, status: 'pending')
    publish(order, 'order.placed')

    expect(order.activities.reload.map(&:kind)).to contain_exactly('order.placed', 'payment.completed')
    expect(order.activities.find_by(kind: 'payment.completed')).to have_attributes(category: 'payments')
    expect(order.activities.find_by(kind: 'payment.completed').details).to include('payment_id' => payment.prefixed_id)
  end

  it 'records a split checkout’s payment on each order, for that order’s share' do
    group = create(:order_group, store: store)
    other = create(:completed_order_with_totals, store: store)
    [order, other].each { |placed| placed.update_columns(order_group_id: group.id) }
    payment = create(:payment, order: nil, cart: nil, order_group: group, amount: 30, status: 'completed')
    create(:payment_split, payment: payment, order: order, captured_amount: 10)
    create(:payment_split, payment: payment, order: other, captured_amount: 20)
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
    payment = create(:payment, order: order, cart: nil, amount: order.total, response_code: 'ch_3Pq')
    publish(payment, 'payment.completed')

    expect(order.activities.sole).to have_attributes(kind: 'payment.completed', category: 'payments')
    expect(order.activities.sole.details).to include('payment_id' => payment.prefixed_id, 'transaction_id' => 'ch_3Pq',
                                                     'amount' => Spree::Money::Rounding.format(payment.amount, order.currency))
  end

  it 'records a refund once the money went back, with the refund’s own reference' do
    payment = create(:payment, order: order, cart: nil, amount: order.total, status: 'completed', response_code: 'ch_3Pq')
    refund = create(:refund, payment: payment, amount: 5, transaction_id: 're_9Xy')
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
    return_record = create(:return, order: order)
    change = Spree::OrderChanges::Apply.call(order: order, post_sale_record: return_record,
                                             actions: [{ kind: 'receive_item', variant: line_item.variant, quantity: 1 }]).value
    return_record.publish_event('return.received', nil, order_change_id: change.prefixed_id)

    expect(order.activities.reload.map(&:kind)).to eq(['return.received'])
    expect(order.activities.sole).to have_attributes(order_change: change, category: 'returns')
    expect(order.activities.sole.details).to include('number' => return_record.number)
  end

  it 'shows the restock a received return made on the return’s entry' do
    return_record = create(:approved_return, store: store)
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

  describe 'the customer’s timeline' do
    let(:customer) { order.customer }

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
      credit = create(:store_credit, customer: customer, amount: 25, store: store)
      publish(credit, 'store_credit.created')

      expect(customer.activities.find_by(kind: 'store_credit.created').details).to include('store_credit_id' => credit.prefixed_id,
                                                                                           'amount' => '25.00')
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
