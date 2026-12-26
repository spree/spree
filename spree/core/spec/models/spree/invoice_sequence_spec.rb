require 'spec_helper'

RSpec.describe Spree::InvoiceSequence, type: :model do
  use_record_fixtures

  let!(:entity) do
    Spree::BusinessEntity.create!(
      name: 'Acme Trading 1 GmbH',
      registration_number: 'HRB 123456',
      address: Spree::Address.new(address1: '1 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118')
    )
  end

  def next_number(kind: 'invoice', date: Date.new(2026, 12, 2))
    described_class.transaction { described_class.next_number(business_entity: entity, kind: kind, date: date) }
  end

  it 'numbers each kind from one, per year by default' do
    expect([next_number, next_number, next_number(kind: 'receipt')]).to eq(%w[INV-2026-0001 INV-2026-0002 REC-2026-0001])
    expect(next_number(date: Date.new(2027, 1, 1))).to eq('INV-2027-0001')
  end

  it 'restarts each month when the format names the month' do
    entity.update!(preferred_invoice_number_format: 'FV/{year}/{month}/{number}')

    expect([next_number, next_number(date: Date.new(2027, 1, 5))]).to eq(%w[FV/2026/12/0001 FV/2027/01/0001])
  end

  it 'never restarts when the format names no period' do
    entity.update!(preferred_invoice_number_format: 'INV-{number}')

    expect([next_number, next_number(date: Date.new(2027, 1, 5))]).to eq(%w[INV-0001 INV-0002])
  end

  it 'hands the number back when the transaction fails' do
    described_class.transaction do
      described_class.next_number(business_entity: entity, kind: 'invoice', date: Date.new(2026, 12, 2))
      raise ActiveRecord::Rollback
    end

    expect(next_number).to eq('INV-2026-0001')
  end

  it 'steps over a number an uploaded invoice already holds' do
    order = spree_orders(:placed)
    Spree::Invoice.create!(
      store: order.store, order: order, issuer: entity, kind: 'invoice', source: 'uploaded', number: 'INV-2026-0001',
      issued_on: Date.current, currency: 'USD', total: 100,
      file: { io: StringIO.new("%PDF-1.4\n%invoice\n%%EOF\n"), filename: 'invoice.pdf', content_type: 'application/pdf' }
    )

    expect(next_number).to eq('INV-2026-0002')
  end
end
