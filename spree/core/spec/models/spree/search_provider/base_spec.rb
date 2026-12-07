require 'spec_helper'

module Spree
  RSpec.describe SearchProvider::Base do
    let(:store) { @default_store }
    let(:provider) { described_class.new(store) }

    describe '#narrowing_catalogs' do
      let(:company) { create(:company, store: store) }
      let(:buyer) { create(:user).tap { |user| create(:company_membership, company: company, customer: user) } }
      let!(:catalog) do
        create(:catalog, store: store).tap do |catalog|
          create(:catalog_assignment, catalog: catalog, assignable: company)
          catalog.add_products([create(:product, store: store).id])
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

    it 'has no index version, since it keeps no index of its own' do
      expect(provider.index_version).to be_nil
    end

    describe '#search_and_filter' do
      it 'raises NotImplementedError' do
        expect { provider.search_and_filter(scope: Spree::Product.all) }.to raise_error(NotImplementedError)
      end
    end
  end
end
