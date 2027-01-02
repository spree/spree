require 'spec_helper'

RSpec.describe Spree::Catalog, '.for_buyer' do
  use_record_fixtures

  let(:store) { @default_store }
  let(:customer) { spree_customers(:jane) }
  let(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }
  let!(:catalog) { Spree::Catalog.create!(name: 'Wholesale Catalog 1', active: true, store: store, minimum_order_quantity: 48) }

  before do
    Spree::CompanyMembership.create!(company: company, customer: customer)
    Spree::CatalogAssignment.create!(catalog: catalog, assignable: company)
    Spree::Current.reset_catalog_memos
  end

  # Every catalog-reading surface has to answer from the same set. A caller
  # that knows only the customer must still reach their company's agreement,
  # or a storefront shows one agreement's prices under another's rules.
  it "resolves a customer's sole company without being told it" do
    expect(described_class.for_buyer(store: store, customer: customer)).to eq([catalog])
  end

  it 'honours an explicitly named company' do
    expect(described_class.for_buyer(store: store, customer: customer, company: company)).to eq([catalog])
  end

  it 'resolves nothing for a customer with no standing' do
    expect(described_class.for_buyer(store: store, customer: spree_customers(:sam))).to be_empty
  end

  # Guessing would put one business's agreement on another's purchase.
  it 'refuses to guess between two memberships' do
    Spree::CompanyMembership.create!(company: Spree::Company.create!(name: 'Acme Corp 2', store: store), customer: customer)

    expect(described_class.for_buyer(store: store, customer: customer)).to be_empty
  end

  # A membership carried over from an older multi-store install must not
  # reach here.
  it 'ignores a membership at a company in another store' do
    other_customer = spree_customers(:sam)
    other_company = Spree::Company.create!(name: 'Acme Corp 3', store: spree_stores(:other))
    Spree::CompanyMembership.new(
      company: other_company,
      customer: other_customer,
      role: other_company.buyer_role
    ).tap { |legacy| legacy.save!(validate: false) }

    expect(described_class.for_buyer(store: store, customer: other_customer)).to be_empty
  end

  # A bare id match would resolve a company for anything answering #id — an
  # admin user sharing an id with a customer, a value object off a request.
  it 'resolves nothing for a non-customer that merely answers to an id' do
    impostor = Struct.new(:id).new(customer.id)

    expect(described_class.for_buyer(store: store, customer: impostor)).to be_empty
    expect(Spree::Company.sole_standing_for(store: store, customer: impostor)).to be_nil
  end

  # Catalog resolution asks for the company on every entry, and a listing
  # prices every variant through that path.
  it 'resolves the buyer only once per request' do
    Spree::Current.store = store
    Spree::Current.reset_catalog_memos
    queries = 0
    subscriber = ActiveSupport::Notifications.subscribe('sql.active_record') do |*, payload|
      queries += 1 if payload[:sql].to_s.include?('spree_companies') && !payload[:name].to_s.include?('SCHEMA')
    end

    5.times { described_class.for_buyer(store: store, customer: customer) }
    ActiveSupport::Notifications.unsubscribe(subscriber)

    expect(queries).to eq(1)
  end

  # The request memo keys on an id, so an admin and a customer sharing one
  # would share an entry — whichever resolved first deciding for both.
  it 'keeps a non-customer out of the request memo in either order' do
    Spree::Current.store = store
    impostor = Struct.new(:id).new(customer.id)

    Spree::Current.reset_catalog_memos
    expect(Spree::Current.standing_company_for(customer)).to eq(company)
    expect(Spree::Current.standing_company_for(impostor)).to be_nil

    Spree::Current.reset_catalog_memos
    expect(Spree::Current.standing_company_for(impostor)).to be_nil
    expect(Spree::Current.standing_company_for(customer)).to eq(company)
  end

  describe 'a request that names one of several companies' do
    let(:second) { Spree::Company.create!(name: 'Second', store: store) }

    before do
      Spree::CompanyMembership.create!(company: second, customer: customer)
      Spree::Current.store = store
      Spree::Current.buy_for(second, customer: customer)
    end

    it 'answers for that company, also after the memos are dropped' do
      expect(Spree::Current.standing_company_for(customer)).to eq(second)

      Spree::Current.reset_catalog_memos
      expect(Spree::Current.standing_company_for(customer)).to eq(second)
    end

    it 'answers for no one else and in no other store' do
      expect(Spree::Current.standing_company_for(spree_customers(:sam))).to be_nil

      Spree::Current.with_store(spree_stores(:other)) { expect(Spree::Current.standing_company_for(customer)).to be_nil }
    end
  end

  # The same collision one level up: the catalog memo is keyed on an id too,
  # so a non-customer must not reach it in either order.
  it 'keeps a non-customer out of the catalog memo in either order' do
    group = Spree::CustomerGroup.create!(name: 'Customer Group 1', store: store)
    grouped = spree_customers(:sam)
    grouped.customer_groups << group
    group_catalog = Spree::Catalog.create!(name: 'Wholesale Catalog 2', active: true, store: store)
    Spree::CatalogAssignment.create!(catalog: group_catalog, assignable: group)
    Spree::Current.store = store
    impostor = Struct.new(:id).new(grouped.id)

    Spree::Current.reset_catalog_memos
    expect(Spree::Current.catalogs_for(user: grouped)).to eq([group_catalog])
    expect(Spree::Current.catalogs_for(user: impostor)).to be_empty

    Spree::Current.reset_catalog_memos
    expect(Spree::Current.catalogs_for(user: impostor)).to be_empty
    expect(Spree::Current.catalogs_for(user: grouped)).to eq([group_catalog])
  end

  it 'is empty without a store' do
    expect(described_class.for_buyer(store: nil, customer: customer)).to eq([])
  end

  # An inactive company has no agreements — its catalogs neither price nor
  # narrow, whichever way the buyer reaches them
  # (docs/plans/6.2-b2b-company-self-registration.md).
  describe 'the activation policy' do
    it 'resolves no catalogs for an explicitly named inactive company' do
      with_company_activation_policy(inactive: [company]) do
        Spree::Current.reset_catalog_memos

        expect(described_class.for_buyer(store: store, customer: customer, company: company)).to be_empty
      end
    end

    it 'does not resolve a sole standing over an inactive company' do
      with_company_activation_policy(inactive: [company]) do
        Spree::Current.reset_catalog_memos

        expect(Spree::Company.sole_standing_for(store: store, customer: customer)).to be_nil
        expect(described_class.for_buyer(store: store, customer: customer)).to be_empty
      end
    end

    # A buyer whose second membership is on a not-yet-activated business is
    # still unambiguous.
    it 'resolves the one active membership past an inactive second one' do
      pending_company = Spree::Company.create!(name: 'Acme Corp 21', store: store)
      Spree::CompanyMembership.create!(company: pending_company, customer: customer)

      with_company_activation_policy(inactive: [pending_company]) do
        Spree::Current.reset_catalog_memos

        expect(Spree::Company.sole_standing_for(store: store, customer: customer)).to eq(company)
        expect(described_class.for_buyer(store: store, customer: customer)).to eq([catalog])
      end
    end
  end
end
