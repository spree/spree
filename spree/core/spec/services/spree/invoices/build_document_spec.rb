require 'spec_helper'

RSpec.describe Spree::Invoices::BuildDocument do
  let(:store) { @default_store }
  let(:order) { create(:completed_order_with_totals, store: store, line_items_count: 2) }
  let(:entity) { store.default_business_entity }

  def build(**options)
    described_class.new(order: order, issuer: entity, kind: 'invoice', number: 'INV-1', issued_on: Date.new(2026, 12, 2), **options).call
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

  it 'says a gift card sold is not subject to VAT' do
    order.line_items.first.product.update_column(:gift_card, true)

    document = build

    expect(document.lines.first.reason).to eq('gift_card')
    expect(document.notes).to eq(['gift_card'])
  end

  it 'takes included tax out of the net amount' do
    item = order.line_items.first
    order.tax_lines.create!(line_item: item, amount: 1.87, rate: 0.23, included: true, label: 'VAT')

    line = build.lines.first

    expect(line).to have_attributes(net: item.discounted_amount - 1.87, tax: 1.87, total: item.discounted_amount)
  end

  it 'names the issuer and the buyer' do
    document = build

    expect(document.issuer).to have_attributes(name: 'Żółw Trading Sp. z o.o.', tax_ids: ['PL5252344078'], registration_number: 'KRS 0000123456')
    expect(document.buyer.name).to eq(order.bill_address.company.presence || order.bill_address.full_name)
    expect(document.buyer.address_lines).to include(order.bill_address.address1)
  end

  it 'prints the company a buyer asked to be invoiced as' do
    request = create(:invoice_request, order: order, company_name: 'Nordwind Handel GmbH', tax_id: 'DE811907980')

    expect(build(invoice_request: request).buyer).to have_attributes(name: 'Nordwind Handel GmbH', tax_ids: ['DE811907980'])
  end

  it 'notes why no VAT is charged' do
    order.tax_lines.create!(line_item: order.line_items.first, amount: 0, rate: 0, label: 'VAT', taxability_reason: 'reverse_charge')

    expect(build.notes).to eq(['reverse_charge'])
  end

  it 'spreads a credit note across the VAT rates, to the cent' do
    order.tax_lines.create!(line_item: order.line_items.first, amount: 2.30, rate: 0.23, included: false, label: 'VAT')
    order.update_columns(total: order.total + 2.30)
    original = create(:invoice, order: order, number: 'INV-1')

    document = described_class.new(order: order, issuer: entity, kind: 'credit_note', number: 'CN-1',
                                   issued_on: Date.current, original: original, amount: 10.01.to_d).call

    expect(document.total).to eq(-10.01)
    expect(document.lines.sum(&:total)).to eq(-10.01)
    expect(document.net_total + document.tax_total).to eq(-10.01)
    expect(document.original_number).to eq('INV-1')
  end

  it 'dates the supply by the store clock' do
    store.update!(preferred_timezone: 'America/Los_Angeles')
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
