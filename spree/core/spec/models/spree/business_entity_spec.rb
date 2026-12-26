require 'spec_helper'

RSpec.describe Spree::BusinessEntity, type: :model do
  use_record_fixtures

  let(:store) { @default_store }

  it 'leaves a store without an entity until the merchant adds one' do
    expect(store.business_entities).to be_empty
    expect(store.default_business_entity).to be_nil
    expect(store.setup_task_done?(:setup_business_entity)).to be(false)
  end

  it "makes a store's first entity its default, and keeps one default" do
    first = Spree::BusinessEntity.create!(
      name: 'Acme Trading 1 GmbH',
      registration_number: 'HRB 123456',
      address: Spree::Address.new(address1: '1 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
      store: store
    )
    expect(first).to be_default

    second = Spree::BusinessEntity.create!(
      name: 'Acme Trading 2 GmbH',
      registration_number: 'HRB 123456',
      address: Spree::Address.new(address1: '2 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
      store: store
    )
    expect(second).not_to be_default

    second.update!(default: true)
    expect(store.business_entities.default).to contain_exactly(second)
  end

  it 'refuses to leave the store without a default' do
    default = Spree::BusinessEntity.create!(
      name: 'Acme Trading 3 GmbH',
      registration_number: 'HRB 123456',
      address: Spree::Address.new(address1: '3 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
      store: store
    )

    expect(default.update(default: false)).to be(false)
    expect(default.reload.destroy).to be(false)
  end

  it 'records the id a tax or accounting system knows the company by' do
    entity = Spree::BusinessEntity.create!(
      name: 'Acme Trading 4 GmbH',
      registration_number: 'HRB 123456',
      address: Spree::Address.new(address1: '4 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
      store: store
    )
    entity.set_external_id('avalara', 'EU-GMBH')

    expect(entity.external_id_for('avalara')).to eq('EU-GMBH')
    expect(store.business_entities.with_external_id('avalara', 'EU-GMBH')).to contain_exactly(entity)
  end

  describe '#missing_details_for' do
    it 'needs an address for every document' do
      entity = Spree::BusinessEntity.create!(
        name: 'Acme Trading 5 GmbH',
        registration_number: 'HRB 123456',
        store: store
      )

      expect(entity.missing_details_for('receipt')).to eq([:address])
      expect(entity.can_issue?('invoice')).to be(false)
      expect(store.reload.setup_task_done?(:setup_business_entity)).to be(false)
    end

    it 'needs a tax number on the invoices and credit notes of an EU company' do
      address = Spree::Address.new(address1: '6 Lovely Street', city: 'Berlin', country_code: 'DE', postal_code: '10115')
      entity = Spree::BusinessEntity.create!(
        name: 'Acme Trading 6 GmbH',
        registration_number: 'HRB 123456',
        store: store,
        address: address
      )

      expect(entity.missing_details_for('invoice')).to eq([:tax_identifier])
      expect(entity.missing_details_for('credit_note')).to eq([:tax_identifier])
      expect(entity.can_issue?('receipt')).to be(true)

      entity.update!(tax_identifiers_attributes: [{ kind: 'eu_vat', value: 'DE811907980' }])
      expect(entity.reload.can_issue?('invoice')).to be(true)
      expect(store.reload.setup_task_done?(:setup_business_entity)).to be(true)
    end

    it 'needs no tax number outside the EU' do
      expect(Spree::BusinessEntity.create!(
        name: 'Acme Trading 7 GmbH',
        registration_number: 'HRB 123456',
        address: Spree::Address.new(address1: '7 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
        store: store
      ).can_issue?('invoice')).to be(true)
    end
  end

  it 'needs the number in every number format' do
    entity = Spree::BusinessEntity.new(
      name: 'Acme Trading 8 GmbH',
      registration_number: 'HRB 123456',
      address: Spree::Address.new(address1: '8 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
      store: store,
      preferred_invoice_number_format: 'INV-{year}'
    )

    expect(entity).not_to be_valid
    expect(entity.errors[:invoice_number_format]).to be_present
  end

  it 'replaces its tax identifiers' do
    entity = Spree::BusinessEntity.create!(
      name: 'Acme Trading 9 GmbH',
      registration_number: 'HRB 123456',
      address: Spree::Address.new(address1: '9 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
      store: store,
      tax_identifiers_attributes: [{ kind: 'eu_vat', value: 'DE 811907980' }]
    )
    entity.update!(tax_identifiers_attributes: [{ kind: 'eu_vat', value: 'PL5252344078' }, { kind: 'gb_vat', value: 'GB123456789' }])

    expect(entity.reload.tax_identifiers.pluck(:kind, :value)).to contain_exactly(%w[eu_vat PL5252344078], %w[gb_vat GB123456789])
  end

  describe 'a company registered for VAT in several EU countries' do
    let(:entity) do
      numbers = [{ kind: 'eu_vat', value: 'DE811907980' }, { kind: 'eu_vat', value: 'PL5252344078' }]
      Spree::BusinessEntity.create!(
        name: 'Acme Trading 10 GmbH',
        registration_number: 'HRB 123456',
        address: Spree::Address.new(address1: '10 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
        store: store,
        tax_identifiers_attributes: numbers
      )
    end

    it 'holds one EU VAT number per country' do
      expect(entity.reload.tax_identifiers.map { |identifier| [identifier.kind, identifier.country_code] }).
        to contain_exactly(%w[eu_vat DE], %w[eu_vat PL])
    end

    it 'refuses a second number for a country, on the number that came second' do
      numbers = [{ kind: 'eu_vat', value: 'DE811907980' }, { kind: 'eu_vat', value: 'PL5252344078' },
                 { kind: 'eu_vat', value: 'DE100000008' }]

      expect(entity.update(tax_identifiers_attributes: numbers)).to be(false)
      expect(entity.errors.full_messages.join).to include('is a second EU VAT number for Germany')
      expect(entity.reload.tax_identifiers.count).to eq(2)
    end

    it 'refuses a number changed on its own to the country of another, wherever it sits in the list' do
      german = Spree::TaxIdentifier.find(entity.tax_identifiers.min_by(&:id).id)

      expect(german.update(value: 'PL1234563218')).to be(false)
      expect(german.errors.full_messages.join).to include('is a second EU VAT number for Poland')
    end

    it 'still holds one number of a kind that names no country' do
      numbers = [{ kind: 'gb_vat', value: 'GB123456789' }, { kind: 'gb_vat', value: 'GB987654321' }]
      entity = Spree::BusinessEntity.new(
        name: 'Acme Trading 11 GmbH',
        registration_number: 'HRB 123456',
        address: Spree::Address.new(address1: '11 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
        store: store,
        tax_identifiers_attributes: numbers
      )

      expect(entity).not_to be_valid
      expect(entity.errors.full_messages.join).to include('is a second UK VAT number')
    end

    it 'refuses a save that would add a second number for a country another save added meanwhile' do
      entity.update!(tax_identifiers_attributes: [{ kind: 'eu_vat', value: 'PL5252344078' }])
      stale = described_class.find(entity.id)
      stale.tax_identifiers.load
      entity.update!(tax_identifiers_attributes: [{ kind: 'eu_vat', value: 'PL5252344078' }, { kind: 'eu_vat', value: 'DE811907980' }])

      numbers = [{ kind: 'eu_vat', value: 'PL5252344078' }, { kind: 'eu_vat', value: 'DE100000008' }]
      expect(stale.update(tax_identifiers_attributes: numbers)).to be(false)
      expect(stale.errors.full_messages.join).to include('changed by someone else')
      expect(entity.reload.tax_identifiers.pluck(:value)).to contain_exactly('PL5252344078', 'DE811907980')
    end

    it 'writes nothing at all when it refuses that save, within a transaction of its own' do
      entity.update!(tax_identifiers_attributes: [{ kind: 'eu_vat', value: 'PL5252344078' }])
      stale = described_class.find(entity.id)
      stale.tax_identifiers.load
      entity.update!(tax_identifiers_attributes: [{ kind: 'eu_vat', value: 'PL5252344078' }, { kind: 'eu_vat', value: 'DE811907980' }])

      described_class.transaction do
        numbers = [{ kind: 'eu_vat', value: 'PL5252344078' }, { kind: 'eu_vat', value: 'DE100000008' }]
        expect(stale.update(name: 'Renamed GmbH', address: { address1: 'New street 2' }, tax_identifiers_attributes: numbers)).to be(false)
      end

      expect(entity.reload.name).not_to eq('Renamed GmbH')
      expect(entity.address.reload.address1).not_to eq('New street 2')
      expect(entity.tax_identifiers.pluck(:value)).to contain_exactly('PL5252344078', 'DE811907980')
    end

    it 'keeps the numbers of the last list assigned before a save' do
      entity.tax_identifiers_attributes = []
      entity.tax_identifiers_attributes = [{ kind: 'eu_vat', value: 'DE811907980' }]
      entity.save!

      expect(entity.reload.tax_identifiers.pluck(:value)).to eq(['DE811907980'])
    end

    it 'keeps the row of a number that stays, and of one corrected within its country' do
      german, polish = entity.tax_identifiers.sort_by(&:value)

      numbers = [{ kind: 'eu_vat', value: 'FR40303265045' }, { kind: 'eu_vat', value: 'DE100000008' },
                 { kind: 'eu_vat', value: 'PL5252344078' }]
      entity.update!(tax_identifiers_attributes: numbers)

      expect(entity.reload.tax_identifiers.pluck(:value)).to contain_exactly('FR40303265045', 'DE100000008', 'PL5252344078')
      expect(german.reload.value).to eq('DE100000008')
      expect(polish.reload.value).to eq('PL5252344078')
    end

    it 'swaps one country for another in one save' do
      entity.update!(tax_identifiers_attributes: [{ kind: 'eu_vat', value: 'FR40303265045' }, { kind: 'eu_vat', value: 'PL5252344078' }])

      expect(entity.reload.tax_identifiers.pluck(:value)).to contain_exactly('FR40303265045', 'PL5252344078')
    end
  end

  it 'cannot be deleted once it has issued an invoice' do
    Spree::BusinessEntity.create!(
      name: 'Acme Trading 12 GmbH',
      registration_number: 'HRB 123456',
      address: Spree::Address.new(address1: '12 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
      store: store
    )
    entity = Spree::BusinessEntity.create!(
      name: 'Acme Trading 13 GmbH',
      registration_number: 'HRB 123456',
      address: Spree::Address.new(address1: '13 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
      store: store
    )
    order = spree_orders(:placed)
    order.market.update!(business_entity: entity)
    Spree::Invoice.create!(
      order: order,
      store: store,
      issuer: entity,
      kind: 'invoice',
      source: 'uploaded',
      number: 'INV-2026-0001',
      issued_on: Date.current,
      currency: 'USD',
      total: 100,
      net_total: 81.30,
      tax_total: 18.70,
      file: { io: StringIO.new("%PDF-1.4\n%invoice\n%%EOF\n"), filename: 'invoice.pdf', content_type: 'application/pdf' }
    )

    expect(entity.destroy).to be(false)
  end

  describe 'issuing' do
    let!(:default_entity) do
      Spree::BusinessEntity.create!(
        name: 'Acme Trading 14 GmbH',
        registration_number: 'HRB 123456',
        address: Spree::Address.new(address1: '14 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
        store: store
      )
    end

    it 'issues for the market it is assigned to, and the default entity otherwise' do
      order = spree_orders(:placed)
      expect(Spree::Invoice.issuer_for(order)).to eq(default_entity)

      entity = Spree::BusinessEntity.create!(
        name: 'Acme Trading 15 GmbH',
        registration_number: 'HRB 123456',
        address: Spree::Address.new(address1: '15 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
        store: store
      )
      order.market.update!(business_entity: entity)
      expect(Spree::Invoice.issuer_for(order.reload)).to eq(entity)
    end

    it 'gives consumers the document it is set to, and business buyers an invoice' do
      entity = default_entity
      order = spree_orders(:placed)

      expect(entity.document_kind_for(order)).to eq('receipt')
      entity.consumer_document = 'invoice'
      expect(entity.document_kind_for(order)).to eq('invoice')
      entity.consumer_document = 'none'
      expect(entity.document_kind_for(order)).to be_nil

      Spree::TaxIdentifier.create!(kind: 'eu_vat', value: 'DE100000016', owner: order)
      expect(entity.document_kind_for(order.reload)).to eq('invoice')
    end

    it 'gives an invoice to a buyer who asked for one, also once the request is fulfilled' do
      entity = Spree::BusinessEntity.create!(
        name: 'Acme Trading 16 GmbH',
        registration_number: 'HRB 123456',
        address: Spree::Address.new(address1: '16 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
        store: store
      )
      order = spree_orders(:placed)
      Spree::InvoiceRequest.create!(order: order, store: store, status: 'fulfilled', company_name: 'Acme GmbH', tax_id: 'DE123456789')

      expect(entity.document_kind_for(order)).to eq('invoice')
    end

    it 'refuses a consumer document it does not know' do
      entity = Spree::BusinessEntity.new(
        name: 'Acme Trading 17 GmbH',
        registration_number: 'HRB 123456',
        address: Spree::Address.new(address1: '17 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
        store: store,
        consumer_document: 'fiscal_receipt'
      )

      expect(entity).not_to be_valid
      expect(entity.errors[:consumer_document]).to be_present
    end
  end
end
