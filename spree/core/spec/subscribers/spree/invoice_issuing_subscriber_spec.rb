require 'spec_helper'

RSpec.describe Spree::InvoiceIssuingSubscriber do
  use_record_fixtures

  let(:store) { @default_store }
  let(:order) { spree_orders(:placed) }
  let(:subscriber) { described_class.new }
  let!(:entity) do
    Spree::BusinessEntity.create!(
      name: 'Acme Trading 1 GmbH',
      registration_number: 'HRB 123456',
      address: Spree::Address.new(address1: '1 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
      store: store
    )
  end

  def event(record, name, metadata: {})
    double('Event', name: name, payload: { 'id' => record.prefixed_id }, metadata: metadata, matches?: false)
  end

  before { allow_any_instance_of(Spree::Order).to receive(:paid?).and_return(true) }

  context 'with automatic issuing on' do
    before { allow_any_instance_of(Spree::Store).to receive(:prefers_auto_issue_invoices?).and_return(true) }

    it 'issues a receipt when an order is paid, once' do
      2.times { subscriber.call(event(order, 'order.paid')) }

      expect(order.invoices.pluck(:kind, :source)).to eq([%w[receipt generated]])
    end

    it 'issues nothing to a consumer of an entity that gives consumers no document' do
      store.default_business_entity.update!(consumer_document: 'none')
      subscriber.call(event(order, 'order.paid'))
      expect(order.invoices).to be_empty

      Spree::TaxIdentifier.create!(kind: 'eu_vat', value: 'DE100000016', owner: order)
      subscriber.call(event(order.reload, 'order.paid'))
      expect(order.invoices.pluck(:kind)).to eq(['invoice'])
    end

    it 'waits for an order paid at checkout to be placed' do
      cart = spree_orders(:unpacked)
      subscriber.call(event(cart, 'order.paid'))
      expect(cart.invoices).to be_empty

      subscriber.call(event(order, 'order.placed'))
      expect(order.invoices.pluck(:kind)).to eq(['receipt'])
    end

    it 'waits for a placed order to be paid' do
      allow_any_instance_of(Spree::Order).to receive(:paid?).and_return(false)

      subscriber.call(event(order, 'order.placed'))

      expect(order.invoices).to be_empty
    end

    it 'issues the invoice a buyer asks for, in place of the receipt' do
      subscriber.call(event(order, 'order.paid'))
      request = Spree::InvoiceRequest.create!(order: order, store: store, company_name: 'Acme GmbH', tax_id: 'DE123456789')

      subscriber.call(event(request, 'order.invoice_requested'))

      expect(order.invoices.invoices.first.original_invoice).to eq(order.invoices.find_by(kind: 'receipt'))
      expect(request.reload).to be_fulfilled
    end

    it 'issues a credit note for a completed refund, once' do
      subscriber.call(event(order, 'order.paid'))
      payment = Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-1',
        order: order,
        amount: order.total,
        status: 'completed'
      )
      refund = Spree::Refund.create!(
        transaction_id: 'refund-1',
        reason: Spree::RefundReason.create!(name: 'Goodwill 1'),
        status: 'completed',
        payment: payment,
        amount: 10
      )

      # A manual payment method's refund is complete when its creation is
      # heard; only its payment's announcement issues.
      expect(described_class.subscription_patterns).not_to include('refund.created')

      2.times { subscriber.call(event(payment, 'payment.refunded', metadata: { 'refund_id' => refund.prefixed_id })) }

      notes = order.invoices.where(kind: 'credit_note')
      expect(notes.pluck(:total)).to eq([-10])
      expect(notes.first.metadata).to eq('refund_id' => refund.prefixed_id)
    end

    it 'issues a credit note for a refund paid as store credit' do
      subscriber.call(event(order, 'order.paid'))
      Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-2',
        order: order,
        amount: order.total,
        status: 'completed'
      )
      credit = Spree::StoreCredit.create!(
        store: store,
        customer: order.customer,
        created_by: spree_admin_users(:admin),
        refunded_order: order,
        amount: 10,
        currency: order.currency
      )

      subscriber.call(event(credit, 'store_credit.created'))

      expect(order.invoices.where(kind: 'credit_note').pluck(:total)).to eq([-10])
    end

    it 'credits and reissues the receipt when a change moves the order total' do
      subscriber.call(event(order, 'order.paid'))
      receipt = order.invoices.first
      order_change = Spree::OrderChange.create!(order: order, status: 'requested', requested_at: Time.current)
      order_change.actions.create!(kind: 'update_item', line_item: order.line_items.first, quantity: 2)
      Spree::OrderChanges::Confirm.call(order_change: order_change)

      2.times { subscriber.call(event(order_change, 'order_change.confirmed')) }

      expect(order.invoices.order(:id).pluck(:kind, :total)).to eq(
        [['receipt', receipt.total], ['credit_note', -receipt.total], ['receipt', order.reload.total]]
      )
      expect(order.total).to be > receipt.total
    end

    it 'issues a free order its document again, with no credit note, when a change gives it a total' do
      total = order.total
      order.update_columns(total: 0)
      subscriber.call(event(order, 'order.paid'))
      order_change = Spree::OrderChange.create!(order: order, status: 'confirmed', previous_total: 0, new_total: total)
      order.update_columns(total: total)

      2.times { subscriber.call(event(order_change, 'order_change.confirmed')) }

      expect(order.invoices.order(:id).pluck(:kind, :total)).to eq([['receipt', 0], ['receipt', total]])
    end

    it 'issues nothing more when a change is heard again after a later one replaced its document' do
      total = order.total
      order.update_columns(total: 0)
      subscriber.call(event(order, 'order.paid'))
      first = Spree::OrderChange.create!(order: order, status: 'confirmed', previous_total: 0, new_total: total)
      order.update_columns(total: total)
      subscriber.call(event(first, 'order_change.confirmed'))
      second = Spree::OrderChange.create!(order: order, status: 'confirmed', previous_total: total, new_total: total + 10)
      order.update_columns(total: total + 10)
      subscriber.call(event(second, 'order_change.confirmed'))

      expect { subscriber.call(event(first, 'order_change.confirmed')) }.not_to(change { order.invoices.count })
    end

    it 'issues a free receipt again when a later change takes the total back to nothing' do
      total = order.total
      order.update_columns(total: 0)
      subscriber.call(event(order, 'order.paid'))
      first = Spree::OrderChange.create!(order: order, status: 'confirmed', previous_total: 0, new_total: total)
      order.update_columns(total: total)
      subscriber.call(event(first, 'order_change.confirmed'))
      second = Spree::OrderChange.create!(order: order, status: 'confirmed', previous_total: total, new_total: 0)
      order.update_columns(total: 0)

      subscriber.call(event(second, 'order_change.confirmed'))

      documents = order.invoices.order(:id)
      expect(documents.pluck(:kind, :total)).to eq([['receipt', 0], ['receipt', total], ['credit_note', -total], ['receipt', 0]])
      expect(Spree::Invoice.standing_for(order)).to eq([documents.last])
    end

    it 'leaves the document another delivery of the same change just issued' do
      total = order.total
      order.update_columns(total: 0)
      subscriber.call(event(order, 'order.paid'))
      order_change = Spree::OrderChange.create!(order: order, status: 'confirmed', previous_total: 0, new_total: total)
      order.update_columns(total: total)
      # The other delivery issues the new receipt after this one has looked for it.
      raced = false
      allow(Spree::Invoice).to receive(:standing_for).and_wrap_original do |standing_for, *args|
        unless raced
          raced = true
          Spree::Invoices::Generate.call(order: order, kind: 'receipt', order_change: order_change)
        end
        standing_for.call(*args)
      end

      subscriber.call(event(order_change, 'order_change.confirmed'))

      expect(order.invoices.order(:id).pluck(:kind, :total)).to eq([['receipt', 0], ['receipt', total]])
    end

    it 'issues the new document on a retry that finds only the credit note' do
      subscriber.call(event(order, 'order.paid'))
      receipt = order.invoices.first
      order_change = Spree::OrderChange.create!(
        order: order,
        status: 'confirmed',
        previous_total: order.total,
        new_total: order.total + 10
      )
      order.update_columns(total: order.total + 10)
      Spree::Invoices::Generate.call(order: order, kind: 'credit_note', original_invoice: receipt, order_change: order_change)

      2.times { subscriber.call(event(order_change, 'order_change.confirmed')) }

      expect(order.invoices.order(:id).pluck(:kind, :total)).to eq(
        [['receipt', receipt.total], ['credit_note', -receipt.total], ['receipt', order.total]]
      )
    end

    it 'issues no credit note for the refund that settles a lowered total' do
      subscriber.call(event(order, 'order.paid'))
      payment = Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-3',
        order: order,
        amount: order.total,
        status: 'completed'
      )
      order_change = Spree::OrderChange.create!(
        order: order,
        status: 'confirmed',
        previous_total: order.total,
        new_total: order.total - 10
      )
      order.update_columns(total: order.total - 10)
      subscriber.call(event(order_change, 'order_change.confirmed'))
      refund = Spree::Refund.create!(
        transaction_id: 'refund-2',
        reason: Spree::RefundReason.create!(name: 'Goodwill 2'),
        status: 'completed',
        payment: payment,
        amount: 10
      )

      subscriber.call(event(payment, 'payment.refunded', metadata: { 'refund_id' => refund.prefixed_id }))

      expect(order.invoices.where(kind: 'credit_note').pluck(:total)).to eq([-(order.total + 10)])
      expect(order.invoices.where(kind: 'receipt').order(:id).last.total).to eq(order.total)
    end

    it 'leaves a refund alone when Spree did not issue the sale document' do
      Spree::Invoice.create!(
        order: order,
        store: store,
        issuer: entity,
        kind: 'invoice',
        source: 'uploaded',
        number: 'INV-1',
        issued_on: Date.current,
        currency: 'USD',
        total: 100,
        net_total: 81.30,
        tax_total: 18.70,
        file: { io: StringIO.new("%PDF-1.4\n%invoice\n%%EOF\n"), filename: 'invoice.pdf', content_type: 'application/pdf' }
      )
      payment = Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-4',
        order: order,
        amount: order.total,
        status: 'completed'
      )
      refund = Spree::Refund.create!(
        transaction_id: 'refund-3',
        reason: Spree::RefundReason.create!(name: 'Goodwill 3'),
        status: 'completed',
        payment: payment,
        amount: 10
      )

      subscriber.call(event(payment, 'payment.refunded', metadata: { 'refund_id' => refund.prefixed_id }))

      expect(order.invoices.where(kind: 'credit_note')).to be_empty
    end

    it 'leaves an order its seller invoices alone' do
      order.update_column(:seller_id, spree_sellers(:newcomer).id)

      subscriber.call(event(order, 'order.paid'))

      expect(order.invoices).to be_empty
    end
  end

  it 'issues nothing while automatic issuing is off' do
    subscriber.call(event(order, 'order.paid'))

    expect(order.invoices).to be_empty
  end
end
