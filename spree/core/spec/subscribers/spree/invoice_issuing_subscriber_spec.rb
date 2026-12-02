require 'spec_helper'

RSpec.describe Spree::InvoiceIssuingSubscriber do
  let(:store) { @default_store }
  let(:order) { create(:completed_order_with_totals, store: store) }
  let(:subscriber) { described_class.new }

  def event(record, name, metadata: {})
    double('Event', name: name, payload: { 'id' => record.prefixed_id }, metadata: metadata, matches?: false)
  end

  before { allow_any_instance_of(Spree::Order).to receive(:paid?).and_return(true) }

  context 'with automatic issuing on' do
    before { store.update!(preferred_auto_issue_invoices: true) }

    it 'issues a receipt when an order is paid, once' do
      2.times { subscriber.call(event(order, 'order.paid')) }

      expect(order.invoices.pluck(:kind, :source)).to eq([%w[receipt generated]])
    end

    it 'issues nothing to a consumer of an entity that gives consumers no document' do
      store.default_business_entity.update!(consumer_document: 'none')
      subscriber.call(event(order, 'order.paid'))
      expect(order.invoices).to be_empty

      create(:tax_identifier, owner: order)
      subscriber.call(event(order.reload, 'order.paid'))
      expect(order.invoices.pluck(:kind)).to eq(['invoice'])
    end

    it 'waits for an order paid at checkout to be placed' do
      cart = create(:order_with_totals, store: store)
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
      request = create(:invoice_request, order: order)

      subscriber.call(event(request, 'order.invoice_requested'))

      expect(order.invoices.invoices.first.original_invoice).to eq(order.invoices.find_by(kind: 'receipt'))
      expect(request.reload).to be_fulfilled
    end

    it 'issues a credit note for a completed refund, once' do
      subscriber.call(event(order, 'order.paid'))
      payment = create(:payment, order: order, amount: order.total, status: 'completed')
      refund = create(:refund, payment: payment, amount: 10)

      subscriber.call(event(refund, 'refund.created'))
      subscriber.call(event(payment, 'payment.refunded', metadata: { 'refund_id' => refund.prefixed_id }))

      notes = order.invoices.where(kind: 'credit_note')
      expect(notes.pluck(:total)).to eq([-10])
      expect(notes.first.metadata).to eq('refund_id' => refund.prefixed_id)
    end

    it 'leaves a refund alone when Spree did not issue the sale document' do
      create(:invoice, order: order)
      payment = create(:payment, order: order, amount: order.total, status: 'completed')
      refund = create(:refund, payment: payment, amount: 10)

      subscriber.call(event(refund, 'refund.created'))

      expect(order.invoices.where(kind: 'credit_note')).to be_empty
    end

    it 'leaves an order its seller invoices alone' do
      order.update_column(:seller_id, create(:seller, store: store).id)

      subscriber.call(event(order, 'order.paid'))

      expect(order.invoices).to be_empty
    end
  end

  it 'issues nothing while automatic issuing is off' do
    subscriber.call(event(order, 'order.paid'))

    expect(order.invoices).to be_empty
  end
end
