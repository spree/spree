require 'spec_helper'
require Spree::Emails::Engine.root.join('lib/spree/emails/previews/invoice_preview')

describe Spree::InvoicePreview do
  let(:store) { @default_store }
  let(:issuer) { Spree::BusinessEntity.create!(store: store, name: 'Acme Trading GmbH') }

  it 'renders the commission invoice email in the language the toolbar chose' do
    seller = Spree::Seller.create!(name: 'Seller 1', store: store, billing_email: 'accounts@seller.test')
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
    allow(I18n).to receive(:with_locale).and_call_original

    message = described_class.new(locale: 'DE').commission_invoice_email

    expect(message.subject).to include('COM-1')
    expect(I18n).to have_received(:with_locale).with('de')
  end
end
