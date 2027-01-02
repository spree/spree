require 'spec_helper'

RSpec.describe Spree::Invoices::Create do
  use_record_fixtures

  let(:store) { @default_store }
  let!(:entity) do
    Spree::BusinessEntity.create!(
      name: 'Acme Trading 1 GmbH',
      registration_number: 'HRB 123456',
      address: Spree::Address.new(address1: '1 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
      store: store
    )
  end
  let(:order) { spree_orders(:placed) }
  let(:blob) do
    ActiveStorage::Blob.create_and_upload!(
      io: StringIO.new("%PDF-1.4\n%%EOF\n"), filename: 'fv.pdf', content_type: 'application/pdf',
      service_name: Spree.private_storage_service_name
    )
  end
  let(:attributes) do
    { kind: 'invoice', number: 'FV/2026/11/1', issued_on: Date.current, total: order.total, file_signed_id: blob.signed_id }
  end

  subject(:result) { described_class.call(parent: order, attributes: attributes) }

  it "creates an uploaded invoice issued by the order's seller of record" do
    expect(result).to be_success
    expect(result.value).to have_attributes(source: 'uploaded', issuer: entity, currency: order.currency, store: store)
    expect(result.value.file).to be_attached
  end

  it 'fulfils the open invoice request' do
    request = Spree::InvoiceRequest.create!(order: order, store: store, status: 'open')

    expect(result).to be_success
    expect(request.reload).to have_attributes(status: 'fulfilled', invoice: result.value)
  end

  it 'leaves the request open for a receipt' do
    request = Spree::InvoiceRequest.create!(order: order, store: store, status: 'open')
    described_class.call(parent: order, attributes: attributes.merge(kind: 'receipt'))

    expect(request.reload.status).to eq('open')
  end

  it 'fills in the dates and totals an upload leaves out from the order' do
    result = described_class.call(parent: order, attributes: attributes.slice(:kind, :number, :file_signed_id))

    expect(result.value).to have_attributes(
      issued_on: Date.current, supplied_on: order.completed_at.to_date, total: order.total,
      tax_total: order.tax_total, net_total: order.total - order.tax_total
    )
  end

  it "takes the totals an upload leaves out from the order as it stands under the lock" do
    stale = Spree::Order.find(order.id)
    order.update_columns(total: order.total + 10, additional_tax_total: 3, included_tax_total: 0)
    order.reload

    result = described_class.call(parent: stale, attributes: attributes.slice(:kind, :number, :file_signed_id))

    expect(result.value).to have_attributes(total: order.total, tax_total: 3, net_total: order.total - 3)
  end

  it 'asks a credit note for its own total' do
    result = described_class.call(parent: order, attributes: attributes.slice(:number, :file_signed_id).merge(kind: 'credit_note'))

    expect(result).to be_failure
    expect(result.value.errors[:total]).to be_present
  end

  it 'refuses a credit note giving back more than is left of the invoice it corrects' do
    receipt = described_class.call(parent: order, attributes: attributes.merge(kind: 'receipt', total: 100, net_total: 100, tax_total: 0)).value
    note = attributes.merge(kind: 'credit_note', number: 'CN/1', total: -500, net_total: nil, tax_total: nil, original_invoice_id: receipt.id)

    result = described_class.call(parent: order, attributes: note)

    expect(result).to be_failure
    expect(result.value.errors.full_messages).to include(match(/Total is more than what is left to credit/))
    expect(described_class.call(parent: order, attributes: note.merge(total: -60))).to be_success
    expect(described_class.call(parent: order, attributes: note.merge(number: 'CN/2', total: '-40.01'.to_d))).to be_failure
    expect(described_class.call(parent: order, attributes: note.merge(number: 'CN/2', total: -40))).to be_success
  end

  it 'fails with the validation errors' do
    result = described_class.call(parent: order, attributes: attributes.except(:number))

    expect(result).to be_failure
    expect(result.value.errors[:number]).to be_present
  end

  it "records a commission invoice on a seller payout, issued by the store's business entity" do
    payout = Spree::SellerPayout.create!(
      seller: spree_sellers(:newcomer),
      currency: 'USD',
      amount: 20,
      provider: 'Spree::PayoutProvider::System',
      store: store
    )
    result = described_class.call(parent: payout, attributes: attributes)

    expect(result).to be_success
    expect(result.value).to have_attributes(seller_payout: payout, issuer: entity, order: nil)
  end

  context 'on a draft order' do
    let(:order) { spree_orders(:draft) }

    %w[invoice receipt credit_note].each do |kind|
      it "refuses a #{kind.humanize(capitalize: false)} and records nothing" do
        result = described_class.call(parent: order, attributes: attributes.merge(kind: kind, total: kind == 'credit_note' ? -1 : order.total))

        expect(result).to be_failure
        expect(result.error.to_s).to eq('Only a placed order can have invoices, receipts or credit notes.')
        expect(order.invoices.count).to eq(0)
      end
    end
  end

  it 'refuses an upload before the store has a business entity' do
    entity.delete
    result = described_class.call(parent: order.reload, attributes: attributes)

    expect(result).to be_failure
    expect(result.error.to_s).to include('Settings → Business entities')
  end

  it 'publishes invoice.created', :events do
    allow(Spree::Events).to receive(:publish).and_call_original
    result

    expect(Spree::Events).to have_received(:publish).with('invoice.created', any_args)
  end
end
