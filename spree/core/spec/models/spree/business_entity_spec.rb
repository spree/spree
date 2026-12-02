require 'spec_helper'

RSpec.describe Spree::BusinessEntity, type: :model do
  let(:store) { @default_store }

  it 'gives every store a default entity named after it' do
    expect(store.default_business_entity).to have_attributes(name: store.name, default: true)
  end

  it 'gives a store from before business entities its default when asked' do
    store.business_entities.delete_all

    expect(store.reload.default_business_entity).to have_attributes(name: store.name, default: true)
    expect(store.business_entities.count).to eq(1)
  end

  it 'keeps one default per store' do
    entity = create(:business_entity, store: store, default: true)

    expect(store.business_entities.default).to contain_exactly(entity)
  end

  it 'refuses to leave the store without a default' do
    default = store.default_business_entity

    expect(default.update(default: false)).to be(false)
    expect(default.reload.destroy).to be(false)
  end

  it 'needs the number in every number format' do
    entity = build(:business_entity, store: store, preferred_invoice_number_format: 'INV-{year}')

    expect(entity).not_to be_valid
    expect(entity.errors[:invoice_number_format]).to be_present
  end

  it 'replaces its tax identifiers' do
    entity = create(:business_entity, store: store, tax_identifiers_attributes: [{ kind: 'eu_vat', value: 'DE 811907980' }])
    entity.update!(tax_identifiers_attributes: [{ kind: 'eu_vat', value: 'PL5252344078' }, { kind: 'gb_vat', value: 'GB123456789' }])

    expect(entity.reload.tax_identifiers.pluck(:kind, :value)).to contain_exactly(%w[eu_vat PL5252344078], %w[gb_vat GB123456789])
  end

  it 'cannot be deleted once it has issued an invoice' do
    entity = create(:business_entity, store: store)
    order = create(:completed_order_with_totals, store: store)
    order.market.update!(business_entity: entity)
    create(:invoice, order: order)

    expect(entity.destroy).to be(false)
  end

  describe 'issuing' do
    it 'issues for the market it is assigned to, and the default entity otherwise' do
      order = create(:completed_order_with_totals, store: store)
      expect(Spree::Invoice.issuer_for(order)).to eq(store.default_business_entity)

      entity = create(:business_entity, store: store)
      order.market.update!(business_entity: entity)
      expect(Spree::Invoice.issuer_for(order.reload)).to eq(entity)
    end

    it 'gives consumers the document it is set to, and business buyers an invoice' do
      entity = store.default_business_entity
      order = create(:completed_order_with_totals, store: store)

      expect(entity.document_kind_for(order)).to eq('receipt')
      entity.consumer_document = 'invoice'
      expect(entity.document_kind_for(order)).to eq('invoice')
      entity.consumer_document = 'none'
      expect(entity.document_kind_for(order)).to be_nil

      create(:tax_identifier, owner: order)
      expect(entity.document_kind_for(order.reload)).to eq('invoice')
    end

    it 'refuses a consumer document it does not know' do
      entity = build(:business_entity, store: store, consumer_document: 'fiscal_receipt')

      expect(entity).not_to be_valid
      expect(entity.errors[:consumer_document]).to be_present
    end
  end
end
