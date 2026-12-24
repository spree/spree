require 'spec_helper'

RSpec.describe Spree::CatalogOrderMinimum do
  let(:store) { @default_store }
  let(:catalog) { Spree::Catalog.create!(name: 'Wholesale Catalog 1', active: true, store: store) }

  it 'upcases the currency it is given' do
    minimum = described_class.create!(catalog: catalog, currency: 'usd', amount: 500)

    expect(minimum.currency).to eq('USD')
  end

  it 'refuses a second row for the same currency' do
    described_class.create!(catalog: catalog, currency: 'USD', amount: 500)

    expect(described_class.new(catalog: catalog, currency: 'USD', amount: 500)).not_to be_valid
  end

  it 'enforces the per-currency uniqueness in the database as well' do
    described_class.create!(catalog: catalog, currency: 'USD', amount: 500)

    expect {
      described_class.new(catalog: catalog, currency: 'USD', amount: 100).save(validate: false)
    }.to raise_error(ActiveRecord::RecordNotUnique)
  end

  it 'allows the same catalog a row in another currency' do
    described_class.create!(catalog: catalog, currency: 'USD', amount: 500)

    expect(described_class.new(catalog: catalog, currency: 'EUR', amount: 500)).to be_valid
  end

  it 'refuses a zero amount' do
    expect(described_class.new(catalog: catalog, currency: 'USD', amount: 0)).not_to be_valid
  end
end
