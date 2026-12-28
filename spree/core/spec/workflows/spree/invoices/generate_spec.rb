require 'spec_helper'

RSpec.describe Spree::Invoices::Generate do
  use_record_fixtures

  let(:store) { @default_store }
  let(:order) { spree_orders(:placed) }
  let!(:entity) do
    Spree::BusinessEntity.create!(
      name: 'Acme Trading 1 GmbH',
      registration_number: 'HRB 123456',
      address: Spree::Address.new(address1: '1 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
      store: store
    )
  end

  def generate(**options)
    described_class.call(order: order, **options)
  end

  def request_invoice(**attributes)
    Spree::InvoiceRequest.create!(order: order, store: store, status: 'open', company_name: 'Acme GmbH', **attributes)
  end

  it 'issues a receipt for a consumer, numbered from the entity series, with a PDF' do
    invoice = generate.value

    expect(invoice).to have_attributes(
      kind: 'receipt', source: 'generated', issuer: entity, number: "REC-#{Date.current.year}-0001",
      total: order.total, currency: order.currency
    )
    expect(invoice.file.download).to start_with('%PDF-')
    expect(invoice.net_total + invoice.tax_total).to eq(invoice.total)
  end

  it 'keeps the issuer tax numbers the document printed, and repeats them on its credit note' do
    entity.update!(tax_identifiers_attributes: [{ kind: 'eu_vat', value: 'DE811907980' }, { kind: 'eu_vat', value: 'PL5252344078' }])
    order.fulfillments.first.stock_location.update_columns(country_code: 'PL')
    invoice = generate(kind: 'invoice').value
    expect(invoice.issuer_tax_identifiers).to eq([{ 'kind' => 'eu_vat', 'value' => 'PL5252344078' }])

    entity.update!(tax_identifiers_attributes: [{ kind: 'eu_vat', value: 'DE811907980' }])
    credit_note = generate(kind: 'credit_note', amount: 1.to_d).value

    expect(credit_note.issuer_tax_identifiers).to eq(invoice.issuer_tax_identifiers)
  end

  it 'issues an invoice for a buyer with a tax number' do
    Spree::TaxIdentifier.create!(kind: 'eu_vat', value: 'DE100000016', owner: order)
    order.reload

    expect(generate.value.kind).to eq('invoice')
  end

  it 'issues an invoice for a consumer of an entity that gives consumers invoices' do
    entity.update!(consumer_document: 'invoice')

    expect(generate.value).to have_attributes(kind: 'invoice', number: "INV-#{Date.current.year}-0001")
  end

  it 'issues nothing unasked for a consumer of an entity that gives consumers no document' do
    entity.update!(consumer_document: 'none')

    expect(generate.error.to_s).to eq(I18n.t('spree.invoices.errors.no_consumer_document'))
    expect(generate(kind: 'receipt').value.kind).to eq('receipt')
  end

  it 'issues the requested invoice in place of the receipt, and fulfils the request' do
    receipt = generate.value
    request = request_invoice

    invoice = generate.value

    expect(invoice).to have_attributes(kind: 'invoice', original_invoice: receipt)
    expect(request.reload).to be_fulfilled
  end

  it 'does not issue the same document twice, and skips no number' do
    generate(kind: 'invoice')
    result = generate(kind: 'invoice')

    expect(result).to be_failure
    expect(result.error.to_s).to include('already has this document')
    other = spree_orders(:other_placed)
    expect(described_class.call(order: other, kind: 'invoice').value.number).to end_with('-0002')
  end

  it 'hands the number back when the invoice cannot be saved' do
    allow_any_instance_of(Spree::Invoices::PdfRenderer).to receive(:render).and_return('not a pdf')
    allow_any_instance_of(Spree::Invoice).to receive(:save).and_return(false)
    expect(generate(kind: 'invoice')).to be_failure
    allow_any_instance_of(Spree::Invoice).to receive(:save).and_call_original
    allow_any_instance_of(Spree::Invoices::PdfRenderer).to receive(:render).and_call_original

    expect(generate(kind: 'invoice').value.number).to end_with('-0001')
  end

  it 'issues a credit note for part of the order, against its invoice' do
    invoice = generate(kind: 'invoice').value

    note = generate(kind: 'credit_note', amount: 10).value

    expect(note).to have_attributes(kind: 'credit_note', original_invoice: invoice, total: -10)
    expect(note.net_total + note.tax_total).to eq(-10)
    expect(note.number).to start_with('CN-')
  end

  it 'gives back no more than the order across its credit notes' do
    generate(kind: 'invoice')

    expect(generate(kind: 'credit_note', amount: order.total - 10).value.total).to eq(-(order.total - 10))
    expect(generate(kind: 'credit_note', amount: '10.01'.to_d)).to be_failure
    expect(generate(kind: 'credit_note').value.total).to eq(-10)
    expect(generate(kind: 'credit_note').error.to_s).to include('already give back')
  end

  it 'counts uploaded credit notes, the same rule an upload meets' do
    invoice = generate(kind: 'invoice').value
    Spree::Invoice.create!(
      order: order,
      store: store,
      issuer: entity,
      original_invoice: invoice,
      kind: 'credit_note',
      source: 'uploaded',
      number: 'CREDIT-1',
      issued_on: Date.current,
      currency: 'USD',
      total: -(order.total - 10),
      file: { io: StringIO.new("%PDF-1.4\n%%EOF\n"), filename: 'credit.pdf', content_type: 'application/pdf' }
    )

    expect(generate(kind: 'credit_note', amount: '10.01'.to_d)).to be_failure
    expect(generate(kind: 'credit_note').value.total).to eq(-10)
  end

  it 'corrects what the invoice charged, after the order changed' do
    invoice = generate(kind: 'invoice').value
    order.update_columns(total: order.total - 10)

    note = generate(kind: 'credit_note').value

    expect(invoice.tax_summary).to be_present
    expect(note).to have_attributes(total: -invoice.total, tax_total: -invoice.tax_total, net_total: -invoice.net_total)
  end

  it 'issues the order again once its invoice is credited in full' do
    invoice = generate(kind: 'invoice').value
    generate(kind: 'credit_note')

    expect(Spree::Invoice.standing_for(order)).to be_empty
    expect(generate(kind: 'invoice').value).to have_attributes(kind: 'invoice', original_invoice: nil)
    expect(Spree::Invoice.standing_for(order)).not_to include(invoice)
  end

  it 'credits what is left of the original now, not when the caller read it' do
    invoice = generate(kind: 'invoice').value
    read_earlier = Spree::Invoice.standing_for(order).first
    generate(kind: 'credit_note', amount: 10)

    note = generate(kind: 'credit_note', original_invoice: read_earlier).value

    expect(note.total).to eq(-(invoice.total - 10))
  end

  it "moves the buyer's request to the invoice that reissues it" do
    request = request_invoice
    generate
    generate(kind: 'credit_note')

    reissued = generate(kind: 'invoice', invoice_request: request.reload).value

    expect(request.reload.invoice).to eq(reissued)
  end

  it 'names the company the buyer gave on an invoice issued again by hand' do
    request = request_invoice(company_name: 'Nordwind Handel GmbH')
    generate
    generate(kind: 'credit_note')
    expect(Spree::Invoices::BuildDocument).to receive(:new).with(hash_including(invoice_request: request)).and_call_original

    reissued = generate(kind: 'invoice').value

    expect(request.reload.invoice).to eq(reissued)
  end

  it 'issues a free order its document once' do
    order.update_columns(total: 0)

    expect(generate.value.total).to be_zero
    expect(generate.error.to_s).to eq(I18n.t('spree.invoices.errors.already_issued'))
  end

  it 'issues a free order again once it has a total' do
    total = order.total
    order.update_columns(total: 0)
    free = generate.value
    order.update_columns(total: total)

    expect(generate.value.total).to eq(total)
    expect(Spree::Invoice.standing_for(order)).not_to include(free)
  end

  it 'asks storage for nothing when the document is already issued' do
    generate
    expect(Spree::Invoices::BuildDocument).not_to receive(:logo_for)

    expect(generate).to be_failure
  end

  it "reads the store's logo before the transaction that numbers the document" do
    outside = ApplicationRecord.connection.open_transactions
    inside = nil
    allow(Spree::Invoices::BuildDocument).to receive(:logo_for) { inside = ApplicationRecord.connection.open_transactions and nil }

    generate

    expect(inside).to eq(outside)
  end

  it 'numbers and saves as one business entity when the market moves while the logo is read' do
    moved_to = Spree::BusinessEntity.create!(
      name: 'Acme Trading 2 GmbH',
      registration_number: 'HRB 123456',
      address: Spree::Address.new(address1: '2 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
      store: store
    )
    allow(Spree::Invoices::BuildDocument).to receive(:logo_for) do
      Spree::Market.where(id: order.market_id).update_all(business_entity_id: moved_to.id)
      nil
    end

    invoice = generate(kind: 'invoice').value

    expect(invoice.issuer).to eq(moved_to)
    expect(Spree::InvoiceSequence.where(business_entity: moved_to).sum(:value)).to eq(1)
    expect(Spree::InvoiceSequence.where(business_entity: entity).sum(:value)).to eq(0)
  end

  it 'issues the kind the new business entity gives when the market moves while the logo is read' do
    moved_to = Spree::BusinessEntity.create!(
      name: 'Acme Trading 3 GmbH',
      registration_number: 'HRB 123456',
      address: Spree::Address.new(address1: '3 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
      store: store,
      preferred_consumer_document: 'none'
    )
    allow(Spree::Invoices::BuildDocument).to receive(:logo_for) do
      Spree::Market.where(id: order.market_id).update_all(business_entity_id: moved_to.id)
      nil
    end

    expect(generate.error.to_s).to eq(I18n.t('spree.invoices.errors.no_consumer_document'))
    expect(order.invoices).to be_empty
  end

  it 'corrects a replaced receipt through the invoice that replaced it' do
    receipt = generate.value
    request_invoice
    generate

    expect(receipt.reload.remaining_total).to eq(receipt.total)
    expect(generate(kind: 'credit_note', original_invoice: receipt)).to be_failure
  end

  describe 'a credit note for a refund' do
    let(:refund) { instance_double(Spree::Refund, amount: 10.to_d, prefixed_id: 're_1') }

    def paid(captured, refunded)
      allow_any_instance_of(Spree::Orders::UpdateStatuses).to receive(:money_for).and_return([captured, 0.to_d, refunded])
    end

    it 'credits what the buyer got back' do
      generate(kind: 'invoice')
      paid(order.total, 10.to_d)

      expect(generate(refund: refund).value).to have_attributes(total: -10, metadata: { 'refund_id' => 're_1' })
    end

    # Jobs and requests run with the query cache on. Answered from it, the
    # look under the lock repeats the one made before it and misses the
    # credit note another worker issued meanwhile.
    it 'looks again under the lock, not in the query cache' do
      generate(kind: 'invoice')
      paid(order.total, 10.to_d)
      locked = false
      cached = []
      record = lambda do |*, payload|
        locked ||= payload[:sql].match?(/FOR UPDATE|SAVEPOINT/)
        cached << payload[:sql] if locked && payload[:cached]
      end

      ApplicationRecord.cache do
        ActiveSupport::Notifications.subscribed(record, 'sql.active_record') { generate(refund: refund) }
      end

      expect(cached).to be_empty
    end

    it 'credits nothing when the refund settles a change the documents already follow' do
      generate(kind: 'invoice')
      total = order.total
      order.update_columns(total: total - 10)
      generate(kind: 'credit_note')
      generate(kind: 'invoice')
      paid(total, 10.to_d)

      expect(generate(refund: refund).error.to_s).to eq(I18n.t('spree.invoices.errors.refund_already_credited'))
    end
  end

  it 'rounds a credit note to the currency' do
    generate(kind: 'invoice')

    expect(generate(kind: 'credit_note', amount: '10.005').value.total).to eq(-10.01)
  end

  it 'issues a correction from the entity that issued the original, after the market moved' do
    invoice = generate(kind: 'invoice').value
    order.market.update!(business_entity: Spree::BusinessEntity.create!(
      name: 'Acme Trading 4 GmbH',
      registration_number: 'HRB 123456',
      address: Spree::Address.new(address1: '4 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
      store: store
    ))

    note = generate(kind: 'credit_note', amount: 5).value

    expect(note.issuer).to eq(invoice.issuer)
    expect(note.number).to eq("CN-#{Date.current.year}-0001")
  end

  it 'addresses a credit note to the company its invoice was issued to' do
    request_invoice(company_name: 'Nordwind Handel GmbH', tax_id: 'DE811907980')
    generate(kind: 'invoice')
    allow(Spree::Invoices::BuildDocument).to receive(:new).and_call_original

    generate(kind: 'credit_note', amount: 5)

    expect(Spree::Invoices::BuildDocument).to have_received(:new).
      with(hash_including(invoice_request: have_attributes(company_name: 'Nordwind Handel GmbH')))
  end

  it 'stores the PDF before the invoice is announced' do
    stored = nil
    allow(Spree.invoice_create_workflow).to receive(:call).and_wrap_original do |original, **options|
      stored = options[:attributes][:file].service.exist?(options[:attributes][:file].key)
      original.call(**options)
    end

    generate

    expect(stored).to be(true)
  end

  it 'refuses text the font cannot print, and keeps the number' do
    allow_any_instance_of(Spree::LineItem).to receive(:name).and_return('全自動エスプレッソマシン')

    result = generate(kind: 'invoice')

    expect(result).to be_failure
    expect(result.error.to_s).to include('cannot print')
    allow_any_instance_of(Spree::LineItem).to receive(:name).and_call_original
    expect(generate(kind: 'invoice').value.number).to end_with('-0001')
  end

  it 'refuses a credit note when nothing was issued, or for more than the order' do
    expect(generate(kind: 'credit_note')).to be_failure
    generate
    expect(generate(kind: 'credit_note', amount: order.total + 1)).to be_failure
    expect(generate(kind: 'credit_note', amount: 'NaN')).to be_failure
    expect(generate(kind: 'credit_note', amount: 'abc')).to be_failure
  end

  it 'refuses an order its seller invoices' do
    seller = spree_sellers(:newcomer)
    order.update_column(:seller_id, seller.id)

    result = generate

    expect(result).to be_failure
    expect(result.error.to_s).to include('seller invoices this order')
  end

  it 'refuses a cart' do
    expect(described_class.call(order: spree_orders(:empty))).to be_failure
  end

  it 'refuses a store that has entered no company details' do
    entity.delete
    order.reload

    result = generate

    expect(result).to be_failure
    expect(result.error.to_s).to include('Settings → Business entities')
  end

  it 'refuses an EU company without a tax number, and uses no number' do
    entity.address.update!(country_code: 'DE', state_code: nil, postal_code: '10115', city: 'Berlin')

    result = generate(kind: 'invoice')

    expect(result).to be_failure
    expect(result.error.to_s).to include('needs a tax number')
    expect(order.invoices).to be_empty
    expect(Spree::InvoiceSequence.where(business_entity: entity).sum(:value)).to eq(0)
    expect(generate(kind: 'receipt')).to be_success
  end
end
