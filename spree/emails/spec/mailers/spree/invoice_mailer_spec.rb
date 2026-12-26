require 'spec_helper'
require 'email_spec'

describe Spree::InvoiceMailer, type: :mailer do
  use_record_fixtures

  include EmailSpec::Helpers
  include EmailSpec::Matchers

  let(:store) { @default_store }
  let(:issuer) { Spree::BusinessEntity.create!(store: store, name: 'Acme Trading GmbH') }
  let(:order) { spree_orders(:placed) }
  let(:invoice) { uploaded_invoice(number: 'FV/2026/11/42') }

  def uploaded_invoice(number:, kind: 'invoice')
    Spree::Invoice.create!(
      order: order,
      store: store,
      issuer: issuer,
      kind: kind,
      source: 'uploaded',
      number: number,
      issued_on: Date.current,
      currency: 'USD',
      total: 100,
      file: { io: StringIO.new("%PDF-1.4\n%invoice\n%%EOF\n"), filename: 'invoice.pdf', content_type: 'application/pdf' }
    )
  end

  describe '#invoice_email' do
    subject(:message) { described_class.invoice_email(invoice) }

    it "goes to the order's buyer, naming the document" do
      expect(message.to).to eq([order.email])
      expect(message.subject).to include('Invoice FV/2026/11/42')
    end

    it 'attaches the PDF' do
      expect(message.attachments.map(&:filename)).to eq([invoice.file.filename.to_s])
      expect(message.attachments.first.body.decoded).to start_with('%PDF')
    end

    it 'records that the invoice was sent once delivered' do
      expect { message.deliver_now }.to change { invoice.reload.sent_at }.from(nil)
    end

    it 'records it on the order’s timeline', events: true do
      message.deliver_now

      expect(order.activities.where(category: 'emails').sole).
        to have_attributes(kind: 'invoice.sent', details: { 'invoice_id' => invoice.prefixed_id, 'number' => 'FV/2026/11/42' })
    end

    it 'leaves the invoice unsent and off the timeline while deliveries are off', events: true do
      message.perform_deliveries = false
      message.deliver_now

      expect(invoice.reload.sent_at).to be_nil
      expect(order.activities.where(category: 'emails')).to be_empty
    end

    it 'reports a failure to record the send without failing the delivery' do
      allow_any_instance_of(Spree::Invoice).to receive(:mark_sent!).and_raise('broken')
      allow(Rails.error).to receive(:report)

      expect { message.deliver_now }.to change { ActionMailer::Base.deliveries.count }.by(1)
      expect(Rails.error).to have_received(:report).with(an_instance_of(RuntimeError), hash_including(source: 'spree.emails'))
    end

    it 'names a receipt as a receipt' do
      receipt = uploaded_invoice(kind: 'receipt', number: 'R-7')

      expect(described_class.invoice_email(receipt).subject).to include('Receipt R-7')
    end
  end

  describe '#commission_invoice_email' do
    let(:seller) { Spree::Seller.create!(name: 'Seller 1', store: store, billing_email: 'accounts@seller.test') }
    let(:invoice) do
      Spree::Invoice.create!(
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
    end

    subject(:message) { described_class.commission_invoice_email(invoice) }

    it "goes to the seller's billing address with the PDF" do
      expect(message.to).to eq(['accounts@seller.test'])
      expect(message.subject).to include('COM-1')
      expect(message.attachments.size).to eq(1)
    end
  end
end
