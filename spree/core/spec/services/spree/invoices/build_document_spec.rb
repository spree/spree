require 'spec_helper'

RSpec.describe Spree::Invoices::BuildDocument do
  use_record_fixtures

  let(:store) { @default_store }
  let(:order) { spree_orders(:placed_pair) }
  let(:entity) do
    Spree::BusinessEntity.create!(
      name: 'Acme Trading 1 GmbH',
      registration_number: 'HRB 123456',
      address: Spree::Address.new(address1: '1 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
      store: store
    )
  end

  def build(kind: 'invoice', **options)
    described_class.new(order: order, issuer: entity, kind: kind, number: 'INV-1', issued_on: Date.new(2026, 12, 2), **options).call
  end

  def uploaded_invoice(number, **attributes)
    Spree::Invoice.create!(
      order: order,
      store: store,
      issuer: entity,
      kind: 'invoice',
      source: 'uploaded',
      number: number,
      issued_on: Date.current,
      currency: 'USD',
      total: 100,
      net_total: 81.30,
      tax_total: 18.70,
      file: { io: StringIO.new("%PDF-1.4\n%invoice\n%%EOF\n"), filename: 'invoice.pdf', content_type: 'application/pdf' },
      **attributes
    )
  end

  before do
    entity.update!(
      name: 'Żółw Trading Sp. z o.o.', registration_number: 'KRS 0000123456',
      tax_identifiers_attributes: [{ kind: 'eu_vat', value: 'PL5252344078' }]
    )
  end

  it 'adds up to the order, line by line and rate by rate' do
    item = order.line_items.first
    order.tax_lines.create!(line_item: item, amount: 2.30, rate: 0.23, included: false, label: 'VAT', taxability_reason: 'standard_rated')
    order.update_columns(total: order.total + 2.30)

    document = build

    expect(document.total).to eq(order.total)
    expect(document.lines.sum(&:total)).to eq(order.total)
    expect(document.tax_total).to eq(2.30)
    expect(document.tax_summary.map(&:tax_rate)).to contain_exactly(0.23, 0)
    expect(document.lines.first).to have_attributes(tax: 2.30, total: item.discounted_amount + 2.30, net: item.discounted_amount)
  end

  it 'says a gift card sold is not subject to VAT, citing the VAT Directive for an EU issuer' do
    order.line_items.first.product.update_column(:gift_card, true)

    document = build

    expect(document.lines.first.reason).to eq('gift_card')
    expect(document.notes).to eq(['gift_card'])
    expect(document.note_texts).to eq([I18n.t('spree.invoices.pdf.reasons_eu.gift_card')])

    entity.tax_identifiers.destroy_all
    expect(build.note_texts).to eq([I18n.t('spree.invoices.pdf.reasons.gift_card')])
  end

  it "prints the issuer's invoice title, footer and tax numbers by kind" do
    entity.update!(invoice_title: 'Faktura VAT', invoice_footer: 'Bank: PL61 1090 1014 0000 0712 1981 2874')

    document = build

    expect(document).to have_attributes(title: 'Faktura VAT', footer: 'Bank: PL61 1090 1014 0000 0712 1981 2874')
    expect(document.issuer.tax_ids.map { |tax_id| [tax_id.kind, tax_id.value] }).to eq([%w[eu_vat PL5252344078]])
    expect(build(kind: 'receipt').title).to be_nil
  end

  describe 'an issuer registered for VAT in several EU countries' do
    let(:fulfillment) { order.fulfillments.first }

    def ship_from(iso, shipped: fulfillment)
      shipped.stock_location.update_columns(country_code: iso)
    end

    def printed(**options)
      build(**options).issuer.tax_ids.map(&:value)
    end

    before do
      entity.address.update_columns(country_code: 'FR')
      numbers = [{ kind: 'eu_vat', value: 'DE811907980' }, { kind: 'eu_vat', value: 'PL5252344078' },
                 { kind: 'eu_vat', value: 'EL094259216' }, { kind: 'eu_vat', value: 'XI434031494' },
                 { kind: 'ch_vat', value: 'CHE-123.456.789' }]
      entity.update!(tax_identifiers_attributes: numbers)
    end

    it 'prints the number of the country the goods ship from, beside the numbers of other kinds' do
      ship_from('DE')

      expect(printed).to contain_exactly('DE811907980', 'CHE-123.456.789')
    end

    it 'reads Greece from an EL number and the United Kingdom from an XI number' do
      ship_from('GR')
      expect(printed).to include('EL094259216')

      ship_from('GB')
      expect(described_class.new(order: order.reload, issuer: entity, kind: 'invoice', number: 'INV-2', issued_on: Date.current).
        call.issuer.tax_ids.map(&:value)).to include('XI434031494')
    end

    it "prints the number of the issuer's own country when it holds none for the ship-from country" do
      ship_from('CZ')
      entity.address.update_columns(country_code: 'DE')

      expect(printed).to contain_exactly('DE811907980', 'CHE-123.456.789')
    end

    it 'prints the first number entered when it holds none for its own country either' do
      ship_from('CZ')
      entity.address.update_columns(country_code: 'US')

      # The Polish number was the entity's first.
      expect(printed).to contain_exactly('PL5252344078', 'CHE-123.456.789')
    end

    it 'prints both numbers for an order shipped from two countries' do
      ship_from('DE')
      second = Spree::Fulfillment.create!(order: order, stock_location: spree_stock_locations(:shop)).tap do |parcel|
        parcel.fulfillment_items.create!(line_item: order.line_items.last, variant: order.line_items.last.variant, quantity: 1)
      end
      order.fulfillments.reset
      ship_from('GR', shipped: second)

      expect(printed).to contain_exactly('DE811907980', 'EL094259216', 'CHE-123.456.789')
    end

    it "prints the number of the issuer's own country for an order that ships nothing" do
      ship_from('DE')
      entity.address.update_columns(country_code: 'GR')
      allow_any_instance_of(Spree::Fulfillment).to receive(:digital?).and_return(true)
      expect(printed).to contain_exactly('EL094259216', 'CHE-123.456.789')

      allow_any_instance_of(Spree::Fulfillment).to receive(:digital?).and_call_original
      fulfillment.update_columns(status: 'canceled')
      expect(described_class.new(order: order.reload, issuer: entity, kind: 'invoice', number: 'INV-2', issued_on: Date.current).
        call.issuer.tax_ids.map(&:value)).to contain_exactly('EL094259216', 'CHE-123.456.789')
    end

    it 'prints on a credit note the numbers of the document it corrects' do
      ship_from('DE')
      original = uploaded_invoice('INV-1', issuer_tax_identifiers: [{ 'kind' => 'eu_vat', 'value' => 'DE811907980' }])
      ship_from('GR')

      expect(printed(kind: 'credit_note', original: original, amount: 5.to_d)).to eq(['DE811907980'])
      # A document that printed no number gives nothing to repeat.
      original.update_columns(issuer_tax_identifiers: [])
      expect(printed(kind: 'credit_note', original: original, amount: 5.to_d)).to contain_exactly('EL094259216', 'CHE-123.456.789')
      expect(printed(kind: 'credit_note', original: uploaded_invoice('INV-0'), amount: 5.to_d)).
        to contain_exactly('EL094259216', 'CHE-123.456.789')
    end
  end

  it "draws the store's logo when it is an image a PDF can embed" do
    png = Base64.decode64('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==')
    logo = double(attached?: true, blob: double(content_type: 'image/png'), download: png)
    allow_any_instance_of(Spree::Store).to receive(:logo).and_return(logo)

    document = build

    expect(document.logo).to eq(png)
    expect(Spree::Invoices::PdfRenderer.new(document).render).to start_with('%PDF-')
  end

  it 'takes included tax out of the net amount' do
    item = order.line_items.first
    order.tax_lines.create!(line_item: item, amount: 1.87, rate: 0.23, included: true, label: 'VAT')

    line = build.lines.first

    expect(line).to have_attributes(net: item.discounted_amount - 1.87, tax: 1.87, total: item.discounted_amount)
  end

  it 'names the issuer and the buyer' do
    document = build

    expect(document.issuer).to have_attributes(
      name: 'Żółw Trading Sp. z o.o.', registration_number: 'KRS 0000123456',
      tax_ids: [have_attributes(kind: 'eu_vat', value: 'PL5252344078')]
    )
    expect(document.buyer.name).to eq(order.bill_address.company.presence || order.bill_address.full_name)
    expect(document.buyer.address_lines).to include(order.bill_address.address1)
  end

  it "names a company's order after the legal entity whose tax number it carries" do
    company = Spree::Company.create!(store: store, name: 'Nordwind Handel GmbH')
    division = Spree::Company.create!(store: store, name: 'Purchasing', kind: 'division', parent: company)
    order.update_columns(company_id: division.id)
    order.bill_address.update_columns(company: nil)

    expect(build.buyer.name).to eq('Nordwind Handel GmbH')
  end

  it 'prints the company a buyer asked to be invoiced as' do
    request = Spree::InvoiceRequest.create!(order: order, store: store, company_name: 'Nordwind Handel GmbH', tax_id: 'DE811907980')

    expect(build(invoice_request: request).buyer).to have_attributes(
      name: 'Nordwind Handel GmbH', tax_ids: [have_attributes(kind: nil, value: 'DE811907980')]
    )
  end

  it 'notes why no VAT is charged' do
    order.tax_lines.create!(line_item: order.line_items.first, amount: 0, rate: 0, label: 'VAT', taxability_reason: 'reverse_charge')

    expect(build.notes).to eq(['reverse_charge'])
  end

  it 'spreads a credit note across the VAT rates, to the cent' do
    order.tax_lines.create!(line_item: order.line_items.first, amount: 2.30, rate: 0.23, included: false, label: 'VAT')
    order.update_columns(total: order.total + 2.30)
    original = uploaded_invoice('INV-1')

    document = described_class.new(order: order, issuer: entity, kind: 'credit_note', number: 'CN-1',
                                   issued_on: Date.current, original: original, amount: 10.01.to_d).call

    expect(document.total).to eq(-10.01)
    expect(document.lines.sum(&:total)).to eq(-10.01)
    expect(document.net_total + document.tax_total).to eq(-10.01)
    expect(document.original_number).to eq('INV-1')
  end

  it 'dates the supply by the store clock' do
    stub_store_preferences(store, timezone: 'America/Los_Angeles')
    order.update_column(:completed_at, Time.utc(2027, 1, 1, 1, 0))

    expect(build.supplied_on).to eq(Date.new(2026, 12, 31))
  end

  it 'renders as a PDF with the diacritics a European invoice needs' do
    pdf = Spree::Invoices::PdfRenderer.new(build).render

    expect(pdf).to start_with('%PDF-')
    expect(pdf.bytesize).to be > 2_000
  end

  it 'refuses to render text the font has no glyphs for' do
    entity.update!(name: '株式会社スプリー')

    expect { Spree::Invoices::PdfRenderer.new(build).render }.to raise_error(Spree::Invoices::PdfRenderer::UnsupportedText)
  end
end
