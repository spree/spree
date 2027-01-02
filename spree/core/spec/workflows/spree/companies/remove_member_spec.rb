require 'spec_helper'

RSpec.describe Spree::Companies::RemoveMember do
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

  it 'removes a member' do
    buyer = Spree::CompanyMembership.create!(customer: spree_customers(:sam), company: company)

    expect(described_class.call(membership: buyer, actor: actor)).to be_success
    expect(Spree::CompanyMembership.exists?(buyer.id)).to be(false)
  end

  it 'lets a Buyer leave' do
    buyer = Spree::CompanyMembership.create!(customer: spree_customers(:sam), company: company)

    expect(described_class.call(membership: buyer, actor: buyer.customer)).to be_success
  end

  it 'refuses removing the last manager for a storefront actor' do
    result = described_class.call(membership: manager, actor: actor)

    expect(result).to be_failure
    expect(result.value.errors[:base]).to be_present
    expect(Spree::CompanyMembership.exists?(manager.id)).to be(true)
  end

  it 'refuses an actor who cannot remove others' do
    buyer = Spree::CompanyMembership.create!(customer: spree_customers(:sam), company: company)
    other_buyer = Spree::CompanyMembership.create!(customer: spree_customers(:ana), company: company).customer

    expect(described_class.call(membership: buyer, actor: other_buyer)).to be_failure
    expect(Spree::CompanyMembership.exists?(buyer.id)).to be(true)
  end

  it 'checks the role the member holds now, not the one loaded earlier' do
    manager_role = company.roles.create!(name: 'member manager', permissions: company.buyer_role.permissions + %w[write_company_members])
    actor = Spree::CompanyMembership.create!(customer: spree_customers(:sam), company: company, role: manager_role).customer
    buyer = Spree::CompanyMembership.create!(customer: spree_customers(:ana), company: company)
    Spree::CompanyMembership.find(buyer.id).update!(role: company.admin_role)

    expect(described_class.call(membership: buyer, actor: actor)).to be_failure
    expect(Spree::CompanyMembership.exists?(buyer.id)).to be(true)
  end

  it 'lets staff remove the last manager' do
    expect(described_class.call(membership: manager)).to be_success
  end
end
