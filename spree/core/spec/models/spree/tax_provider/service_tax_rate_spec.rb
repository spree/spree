require 'spec_helper'

RSpec.describe 'Spree::TaxProvider service tax rate' do
  use_record_fixtures

  let(:store) { @default_store }
  let(:category) do
    Spree::TaxCategory.default(store) || Spree::TaxCategory.create!(
      name: 'Tax Category 1',
      store: store,
      is_default: true
    )
  end
  let(:address) do
    Spree::Address.create!(
      first_name: 'John',
      last_name: 'Doe',
      address1: '1 Lovely Street',
      city: 'New York',
      country_code: 'US',
      state_code: 'NY',
      postal_code: '10118',
      company: 'Company',
      phone: '555-555-0199',
      country_iso: 'DE'
    )
  end

  describe Spree::TaxProvider::Base do
    # A provider that cannot price a service supply says nothing rather than
    # zero, so its caller falls back to a configured default instead of
    # treating silence as "untaxed".
    it 'has no opinion by default' do
      expect(described_class.new.service_tax_rate(address: address, store: store)).to be_nil
    end
  end

  describe Spree::TaxProvider::Internal do
    subject(:provider) { described_class.new }

    it 'reads the rate configured for where the business sits' do
      Spree::TaxRate.create!(name: 'Tax Rate 1', store: store, tax_category: category, amount: 0.19, country_code: 'DE')

      expect(provider.service_tax_rate(address: address, store: store)).to eq(0.19)
    end

    it 'has no opinion when nothing is configured for that jurisdiction' do
      Spree::TaxRate.create!(name: 'Tax Rate 2', store: store, tax_category: category, amount: 0.19, country_code: 'FR')

      expect(provider.service_tax_rate(address: address, store: store)).to be_nil
    end

    it 'has no opinion without an address' do
      expect(provider.service_tax_rate(address: nil, store: store)).to be_nil
    end

    it 'does not read another store rates' do
      other_store = spree_stores(:other)
      other_category = Spree::TaxCategory.create!(name: 'Tax Category 2', store: other_store, is_default: true)
      Spree::TaxRate.create!(
        name: 'Tax Rate 3',
        store: other_store,
        tax_category: other_category,
        amount: 0.19,
        country_code: 'DE'
      )

      expect(provider.service_tax_rate(address: address, store: store)).to be_nil
    end
  end
end
