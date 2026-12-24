require 'spec_helper'

describe Spree::Products::ForContext do
  use_record_fixtures

  let(:store) { @default_store }
  let(:channel) { store.default_channel }
  let!(:listed) { spree_products(:shirt) }
  let!(:also_listed) { spree_products(:cap) }
  let(:customer) { spree_customers(:jane) }

  # The channel lists these two only.
  before { Spree::ProductPublication.where.not(product: [listed, also_listed]).delete_all }

  def resolve(**arguments)
    described_class.call(store: store, channel: channel, **arguments).value
  end

  it 'returns every channel listing for an anonymous buyer' do
    expect(resolve).to contain_exactly(listed, also_listed)
  end

  # Applied here rather than by each caller, so a new read surface cannot
  # show a market what it may not buy by forgetting the scope.
  context 'with a product a market may not buy' do
    let(:europe) do
      Spree::Market.create!(
        countries: [Spree::Country.by_iso('FR')],
        currency: 'USD',
        default_locale: 'en',
        store: store,
        name: 'Europe'
      )
    end

    before { listed.update!(market_availability: 'all_except', market_ids: [europe.prefixed_id]) }

    it 'leaves it out of that market' do
      expect(resolve(market: europe)).to contain_exactly(also_listed)
    end

    it 'leaves it out of a listing the caller scoped already' do
      expect(resolve(market: europe, base: store.products.where(id: listed.id))).to be_empty
    end

    it 'keeps it in every other market' do
      expect(resolve(market: store.default_market)).to contain_exactly(listed, also_listed)
    end

    it "falls back to the request's market when none is given" do
      Spree::Current.market = europe

      expect(resolve).to contain_exactly(also_listed)
    end

    it 'applies no market when told there is none' do
      Spree::Current.market = europe

      expect(resolve(market: nil)).to contain_exactly(listed, also_listed)
    end

    it 'narrows a catalog the buyer resolves to' do
      company = Spree::Company.create!(name: 'Acme Corp 1', store: store)
      catalog = Spree::Catalog.create!(name: 'Wholesale Catalog 1', active: true, store: store)
      Spree::CatalogAssignment.create!(catalog: catalog, assignable: company)
      catalog.add_products([listed.id, also_listed.id])

      expect(resolve(company: company, market: europe)).to contain_exactly(also_listed)
    end
  end

  context 'with a company catalog' do
    let(:company) { Spree::Company.create!(name: 'Acme Corp 2', store: store) }
    let(:catalog) { Spree::Catalog.create!(name: 'Wholesale Catalog 2', active: true, store: store) }

    before do
      Spree::CatalogAssignment.create!(catalog: catalog, assignable: company)
      catalog.add_products([listed.id])
    end

    it 'narrows an explicit node to its effective catalogs' do
      expect(resolve(company: company)).to contain_exactly(listed)
    end

    it 'resolves the node from a sole membership' do
      Spree::CompanyMembership.create!(company: company, customer: customer)

      expect(resolve(customer: customer)).to contain_exactly(listed)
    end

    it 'covers the subtree of the assignment node' do
      division = Spree::Company.create!(name: 'Acme Corp 3', store: store, kind: 'division', parent: company)

      expect(resolve(company: division)).to contain_exactly(listed)
    end

    it 'takes the union across effective catalogs' do
      extra = Spree::Catalog.create!(name: 'Wholesale Catalog 3', active: true, store: store)
      Spree::CatalogAssignment.create!(catalog: extra, assignable: company)
      extra.add_products([also_listed.id])

      expect(resolve(company: company)).to contain_exactly(listed, also_listed)
    end

    it 'refuses to narrow for a buyer with several memberships and no explicit node' do
      Spree::CompanyMembership.create!(company: company, customer: customer)
      Spree::CompanyMembership.create!(company: Spree::Company.create!(name: 'Acme Corp 4', store: store), customer: customer)

      expect(resolve(customer: customer)).to contain_exactly(listed, also_listed)
    end

    # An empty assortment means the whole channel range — a pricing-only
    # overlay. Without this, "everyone sees the public store, this company
    # just gets special prices" would be impossible to express, since giving
    # the company any catalog would hide everything uncataloged.
    it 'lifts the restriction when any effective catalog is uncurated' do
      overlay = Spree::Catalog.create!(name: 'Wholesale Catalog 4', active: true, store: store)
      Spree::CatalogAssignment.create!(catalog: overlay, assignable: company)

      expect(resolve(company: company)).to contain_exactly(listed, also_listed)
    end

    it 'lets a division own overlay open up a parent-restricted range' do
      division = Spree::Company.create!(name: 'Acme Corp 5', store: store, kind: 'division', parent: company)
      overlay = Spree::Catalog.create!(name: 'Wholesale Catalog 5', active: true, store: store)
      Spree::CatalogAssignment.create!(catalog: overlay, assignable: division)

      expect(resolve(company: division)).to contain_exactly(listed, also_listed)
      # The parent itself stays restricted to its curated catalog.
      expect(resolve(company: company)).to contain_exactly(listed)
    end
  end

  context 'with a customer group catalog' do
    it 'narrows to the group catalog when no company applies' do
      group = Spree::CustomerGroup.create!(name: 'Customer Group 1', store: store)
      group.customer_group_users.create!(customer: customer)
      catalog = Spree::Catalog.create!(name: 'Wholesale Catalog 6', active: true, store: store)
      Spree::CatalogAssignment.create!(catalog: catalog, assignable: group)
      catalog.add_products([also_listed.id])

      expect(resolve(customer: customer)).to contain_exactly(also_listed)
    end
  end

  context 'with a channel default catalog' do
    it 'narrows anonymous browsing to it' do
      catalog = Spree::Catalog.create!(name: 'Wholesale Catalog 7', active: true, store: store)
      catalog.add_products([listed.id])
      channel.update!(default_catalog: catalog)

      expect(resolve).to contain_exactly(listed)
    end
  end
end
