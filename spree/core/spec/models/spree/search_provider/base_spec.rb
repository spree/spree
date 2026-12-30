require 'spec_helper'

module Spree
  RSpec.describe SearchProvider::Base do
    use_record_fixtures :catalog

    let(:store) { @default_store }
    let(:provider) { described_class.new(store) }

    describe '#narrowing_catalogs' do
      let(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }
      let(:buyer) { spree_customers(:jane).tap { |user| Spree::CompanyMembership.create!(company: company, customer: user) } }
      let!(:catalog) do
        Spree::Catalog.create!(name: 'Wholesale Catalog 1', active: true, store: store).tap do |catalog|
          Spree::CatalogAssignment.create!(catalog: catalog, assignable: company)
          catalog.add_products([spree_products(:shirt).id])
        end
      end

      it 'names the catalogs that narrow the buyer the Store API assigned' do
        provider.customer = buyer

        expect(provider.send(:narrowing_catalogs)).to eq([catalog])
      end

      it 'names none for a guest' do
        expect(provider.send(:narrowing_catalogs)).to eq([])
      end

      it 'names none for the back office' do
        back_office = described_class.new(store, audience: nil)
        back_office.customer = buyer

        expect(back_office.send(:narrowing_catalogs)).to eq([])
      end
    end

    describe '#search_and_filter' do
      it 'raises NotImplementedError' do
        expect { provider.search_and_filter(scope: Spree::Product.all) }.to raise_error(NotImplementedError)
      end
    end
  end
end
