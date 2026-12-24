require 'spec_helper'

RSpec.describe Spree::Companies::ChangeMemberRole do
  use_record_fixtures

  let(:company) { Spree::Company.create!(name: 'Acme Corp 1') }
  let!(:manager) do
    Spree::CompanyMembership.create!(
      customer: spree_customers(:jane),
      company: company,
      role: company.admin_role
    )
  end
  let(:actor) { manager.customer }

  it 'gives a member another of the company roles' do
    buyer = Spree::CompanyMembership.create!(customer: spree_customers(:sam), company: company)

    expect(described_class.call(membership: buyer, role: company.admin_role, actor: actor)).to be_success
    expect(buyer.reload.role).to eq(company.admin_role)
  end

  it "refuses another company's role" do
    result = described_class.call(membership: manager, role: Spree::Company.create!(name: 'Acme Corp 2').admin_role)

    expect(result).to be_failure
    expect(result.value.errors[:role]).to be_present
  end

  it 'refuses demoting the last manager for a storefront actor' do
    result = described_class.call(membership: manager, role: company.buyer_role, actor: actor)

    expect(result).to be_failure
    expect(manager.reload.role).to eq(company.admin_role)
  end

  it 'refuses an actor who no longer manages members' do
    buyer = Spree::CompanyMembership.create!(customer: spree_customers(:sam), company: company)
    demoted = Spree::CompanyMembership.create!(
      customer: spree_customers(:ana),
      company: company,
      role: company.buyer_role
    ).customer

    result = described_class.call(membership: buyer, role: company.admin_role, actor: demoted)

    expect(result).to be_failure
    expect(result.value.errors[:base]).to be_present
    expect(buyer.reload.role).to eq(company.buyer_role)
  end

  it 'reads the new role as it is now, not as it was when it was loaded' do
    company.admin_role.update!(permissions: %w[write_company_members read_company_profile])
    buyer = Spree::CompanyMembership.create!(
      customer: spree_customers(:sam),
      company: company,
      role: company.roles.create!(name: 'viewer', permissions: %w[read_company_profile])
    )
    role = company.roles.create!(name: 'clerk', permissions: %w[read_company_profile])
    Spree::CompanyRole.find(role.id).update!(permissions: %w[read_company_orders])

    result = described_class.call(membership: buyer, role: role, actor: actor)

    expect(result).to be_failure
    expect(buyer.reload.role.name).to eq('viewer')
  end

  it 'reads the tree as it is now, not as it was when the member was loaded' do
    division = Spree::Company.create!(name: 'Acme Corp 3', store: company.store, kind: 'division', parent: company)
    buyer = Spree::CompanyMembership.create!(customer: spree_customers(:sam), company: division)
    buyer.company.root
    Spree::Company.find(division.id).update!(parent: Spree::Company.create!(name: 'Acme Corp 4', store: company.store))

    result = described_class.call(membership: buyer, role: division.admin_role, actor: actor)

    expect(result).to be_failure
    expect(buyer.reload.role).to eq(division.buyer_role)
  end

  it 'lets staff demote the last manager' do
    expect(described_class.call(membership: manager, role: company.buyer_role)).to be_success
  end
end
