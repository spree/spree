require 'spec_helper'

describe Spree::InvoiceEmailSubscriber do
  use_record_fixtures

  let(:store) { spree_stores(:other) }
  let(:issuer) { Spree::BusinessEntity.create!(store: store, name: 'Acme Trading GmbH') }
  let(:order) do
    spree_orders(:placed).tap do |order|
      order.update_columns(store_id: store.id, channel_id: store.default_channel.id, market_id: store.default_market.id)
    end
  end
  let(:invoice) do
    Spree::Invoice.create!(
      order: order,
      store: store,
      issuer: issuer,
      kind: 'invoice',
      source: 'uploaded',
      number: 'INV-2026-0001',
      issued_on: Date.current,
      currency: 'USD',
      total: 100,
      file: { io: StringIO.new("%PDF-1.4\n%invoice\n%%EOF\n"), filename: 'invoice.pdf', content_type: 'application/pdf' }
    )
  end
  let(:subscriber) { described_class.new }

  def event(record, name)
    double('Event', name: name, payload: { 'id' => record.prefixed_id }, matches?: false)
  end

  it 'emails a new invoice to the buyer' do
    expect { subscriber.call(event(invoice, 'invoice.created')) }.to have_enqueued_job(ActionMailer::MailDeliveryJob).
      with('Spree::InvoiceMailer', 'invoice_email', 'deliver_now', args: [invoice.id, { resend: false }])
  end

  it "stays silent when the store's own system sends invoices" do
    store.update!(preferred_send_invoice_email: false)

    expect { subscriber.call(event(invoice, 'invoice.created')) }.not_to have_enqueued_job(ActionMailer::MailDeliveryJob)
  end

  it 'stays silent when customer emails are off' do
    store.update!(preferred_send_consumer_transactional_emails: false)

    expect { subscriber.call(event(invoice, 'invoice.created')) }.not_to have_enqueued_job(ActionMailer::MailDeliveryJob)
  end

  it 'sends again on request, whatever the automatic setting says' do
    store.update!(preferred_send_invoice_email: false)

    expect { subscriber.call(event(invoice, 'invoice.delivery_requested')) }.to have_enqueued_job(ActionMailer::MailDeliveryJob).
      with('Spree::InvoiceMailer', 'invoice_email', 'deliver_now', args: [invoice.id, { resend: true }])
  end

  it "sends sellers their commission invoices even when the store's own system sends buyer invoices" do
    store.update!(preferred_send_invoice_email: false)
    seller = Spree::Seller.create!(name: 'Seller 1', store: store, billing_email: 'accounts@seller.test')
    commission = Spree::Invoice.create!(
      seller_payout: Spree::SellerPayout.create!(
        currency: 'USD',
        amount: 20,
        provider: 'Spree::PayoutProvider::System',
        seller: seller,
        store: store
      ),
      store: store,
      issuer: issuer,
      kind: 'invoice',
      source: 'uploaded',
      number: 'COM-1',
      issued_on: Date.current,
      currency: 'USD',
      total: 100,
      file: { io: StringIO.new("%PDF-1.4\n%invoice\n%%EOF\n"), filename: 'invoice.pdf', content_type: 'application/pdf' }
    )

    expect { subscriber.call(event(commission, 'invoice.created')) }.to have_enqueued_job(ActionMailer::MailDeliveryJob)
  end

  it 'sends a commission invoice to the seller' do
    seller = Spree::Seller.create!(name: 'Seller 2', store: store, billing_email: 'accounts@seller.test')
    commission = Spree::Invoice.create!(
      seller_payout: Spree::SellerPayout.create!(
        currency: 'USD',
        amount: 20,
        provider: 'Spree::PayoutProvider::System',
        seller: seller,
        store: store
      ),
      store: store,
      issuer: issuer,
      kind: 'invoice',
      source: 'uploaded',
      number: 'COM-1',
      issued_on: Date.current,
      currency: 'USD',
      total: 100,
      file: { io: StringIO.new("%PDF-1.4\n%invoice\n%%EOF\n"), filename: 'invoice.pdf', content_type: 'application/pdf' }
    )

    expect { subscriber.call(event(commission, 'invoice.created')) }.to have_enqueued_job(ActionMailer::MailDeliveryJob).
      with('Spree::InvoiceMailer', 'commission_invoice_email', 'deliver_now', args: [commission.id, { resend: false }])
  end
end
