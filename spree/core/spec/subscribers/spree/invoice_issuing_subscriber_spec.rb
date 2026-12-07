require 'spec_helper'

RSpec.describe Spree::InvoiceIssuingSubscriber do
  let(:store) { @default_store }
  let(:order) { create(:completed_order_with_totals, store: store) }
  let(:subscriber) { described_class.new }
  let!(:entity) { create(:business_entity, store: store) }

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

      # A manual payment method's refund is complete when its creation is
      # heard; only its payment's announcement issues.
      subscriber.call(event(refund, 'refund.created'))
      expect(order.invoices.where(kind: 'credit_note')).to be_empty

      2.times { subscriber.call(event(payment, 'payment.refunded', metadata: { 'refund_id' => refund.prefixed_id })) }

      notes = order.invoices.where(kind: 'credit_note')
      expect(notes.pluck(:total)).to eq([-10])
      expect(notes.first.metadata).to eq('refund_id' => refund.prefixed_id)
    end

    it 'issues a credit note for a refund paid as store credit' do
      subscriber.call(event(order, 'order.paid'))
      create(:payment, order: order, amount: order.total, status: 'completed')
      credit = create(:store_credit, store: store, customer: order.customer || create(:user), refunded_order: order,
                                     amount: 10, currency: order.currency)

      subscriber.call(event(credit, 'store_credit.created'))

      expect(order.invoices.where(kind: 'credit_note').pluck(:total)).to eq([-10])
    end

    it 'credits and reissues the receipt when a change moves the order total' do
      subscriber.call(event(order, 'order.paid'))
      receipt = order.invoices.first
      order_change = create(:requested_order_change, order: order)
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
      order_change = create(:order_change, order: order, status: 'confirmed', previous_total: 0, new_total: total)
      order.update_columns(total: total)

      2.times { subscriber.call(event(order_change, 'order_change.confirmed')) }

      expect(order.invoices.order(:id).pluck(:kind, :total)).to eq([['receipt', 0], ['receipt', total]])
    end

    it 'issues nothing more when a change is heard again after a later one replaced its document' do
      total = order.total
      order.update_columns(total: 0)
      subscriber.call(event(order, 'order.paid'))
      first = create(:order_change, order: order, status: 'confirmed', previous_total: 0, new_total: total)
      order.update_columns(total: total)
      subscriber.call(event(first, 'order_change.confirmed'))
      second = create(:order_change, order: order, status: 'confirmed', previous_total: total, new_total: total + 10)
      order.update_columns(total: total + 10)
      subscriber.call(event(second, 'order_change.confirmed'))

      expect { subscriber.call(event(first, 'order_change.confirmed')) }.not_to(change { order.invoices.count })
    end

    it 'issues a free receipt again when a later change takes the total back to nothing' do
      total = order.total
      order.update_columns(total: 0)
      subscriber.call(event(order, 'order.paid'))
      first = create(:order_change, order: order, status: 'confirmed', previous_total: 0, new_total: total)
      order.update_columns(total: total)
      subscriber.call(event(first, 'order_change.confirmed'))
      second = create(:order_change, order: order, status: 'confirmed', previous_total: total, new_total: 0)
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
      order_change = create(:order_change, order: order, status: 'confirmed', previous_total: 0, new_total: total)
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
      order_change = create(:order_change, order: order, status: 'confirmed', previous_total: order.total, new_total: order.total + 10)
      order.update_columns(total: order.total + 10)
      Spree::Invoices::Generate.call(order: order, kind: 'credit_note', original_invoice: receipt, order_change: order_change)

      2.times { subscriber.call(event(order_change, 'order_change.confirmed')) }

      expect(order.invoices.order(:id).pluck(:kind, :total)).to eq(
        [['receipt', receipt.total], ['credit_note', -receipt.total], ['receipt', order.total]]
      )
    end

    it 'issues no credit note for the refund that settles a lowered total' do
      subscriber.call(event(order, 'order.paid'))
      payment = create(:payment, order: order, amount: order.total, status: 'completed')
      order_change = create(:order_change, order: order, status: 'confirmed', previous_total: order.total, new_total: order.total - 10)
      order.update_columns(total: order.total - 10)
      subscriber.call(event(order_change, 'order_change.confirmed'))
      refund = create(:refund, payment: payment, amount: 10)

      subscriber.call(event(payment, 'payment.refunded', metadata: { 'refund_id' => refund.prefixed_id }))

      expect(order.invoices.where(kind: 'credit_note').pluck(:total)).to eq([-(order.total + 10)])
      expect(order.invoices.where(kind: 'receipt').order(:id).last.total).to eq(order.total)
    end

    it 'leaves a refund alone when Spree did not issue the sale document' do
      create(:invoice, order: order)
      payment = create(:payment, order: order, amount: order.total, status: 'completed')
      refund = create(:refund, payment: payment, amount: 10)

      subscriber.call(event(payment, 'payment.refunded', metadata: { 'refund_id' => refund.prefixed_id }))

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
