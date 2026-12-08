require 'spec_helper'
require Spree::Emails::Engine.root.join('lib/spree/emails/previews/invoice_preview')

describe Spree::InvoicePreview do
  let(:store) { @default_store }

  it 'renders the commission invoice email in the language the toolbar chose' do
    seller = create(:seller, store: store, billing_email: 'accounts@seller.test')
    create(:invoice, :commission, seller_payout: create(:seller_payout, seller: seller, store: store), number: 'COM-1')
    allow(I18n).to receive(:with_locale).and_call_original

    message = described_class.new(locale: 'DE').commission_invoice_email

    expect(message.subject).to include('COM-1')
    expect(I18n).to have_received(:with_locale).with('de')
  end
end
