require 'spec_helper'

describe Spree::CompanyMembership, type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }
  let(:customer) { spree_customers(:jane) }

  it 'is unique per customer and node' do
    Spree::CompanyMembership.create!(company: company, customer: customer)

    expect(Spree::CompanyMembership.new(company: company, customer: customer)).not_to be_valid
  end

  it 'allows the same customer at another node' do
    Spree::CompanyMembership.create!(company: company, customer: customer)

    expect(Spree::CompanyMembership.new(
             company: Spree::Company.create!(name: 'Acme Corp 2', store: store),
             customer: customer
           )).to be_valid
  end

  it 'reaches the store through the company' do
    membership = Spree::CompanyMembership.create!(company: company, customer: customer)

    expect(membership.store).to eq(store)
  end

  describe 'standing' do
    it 'covers the membership node and its subtree' do
      division = Spree::Company.create!(name: 'Acme Corp 3', store: store, kind: 'division', parent: company)
      Spree::CompanyMembership.create!(company: company, customer: customer)

      expect(customer.standing_for?(company)).to be(true)
      expect(customer.standing_for?(division)).to be(true)
      expect(customer.company_standing(store: store)).to contain_exactly(company, division)
    end

    it 'does not cover ancestors or siblings' do
      division = Spree::Company.create!(name: 'Acme Corp 4', store: store, kind: 'division', parent: company)
      sibling = Spree::Company.create!(name: 'Acme Corp 5', store: store, kind: 'division', parent: company)
      Spree::CompanyMembership.create!(company: division, customer: customer)

      expect(customer.standing_for?(company)).to be(false)
      expect(customer.standing_for?(sibling)).to be(false)
    end

    it 'is evaluated per store' do
      elsewhere = Spree::Company.create!(name: 'Acme Corp 6', store: spree_stores(:other))
      Spree::CompanyMembership.new(
        company: elsewhere,
        customer: customer,
        role: elsewhere.buyer_role
      ).tap { |legacy| legacy.save!(validate: false) }

      expect(customer.company_standing(store: store)).to be_empty
    end
  end

  describe 'role' do
    let(:company) { Spree::Company.create!(name: 'Acme Corp 7') }

    it 'is Buyer when none is given' do
      expect(Spree::CompanyMembership.create!(customer: spree_customers(:sam), company: company).role).to eq(company.buyer_role)
    end

    it "refuses another company's role" do
      membership = Spree::CompanyMembership.new(
        customer: spree_customers(:sam),
        company: company,
        role: Spree::Company.create!(name: 'Acme Corp 8').admin_role
      )

      expect(membership).not_to be_valid
      expect(membership.errors[:role]).to be_present
    end
  end

  describe 'lifecycle events', events: true do
    let(:company) { Spree::Company.create!(name: 'Acme Corp 9') }

    before { Spree::Events.reset! }
    after { Spree::Events.reset! }

    it 'publishes created, updated on a role change, and deleted' do
      published = []
      Spree::Events.subscribe('company_membership.*', async: false) { |event| published << event }
      Spree::Events.activate!

      membership = Spree::CompanyMembership.create!(customer: spree_customers(:sam), company: company)
      membership.update!(role: company.admin_role)
      membership.destroy!

      expect(published.map(&:name)).to eq(%w[company_membership.created company_membership.updated company_membership.deleted])
    end
  end
end
