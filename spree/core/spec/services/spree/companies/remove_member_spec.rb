require 'spec_helper'

RSpec.describe Spree::Companies::RemoveMember do
  let(:company) { create(:company) }
  let!(:manager) { create(:company_membership, company: company, role: company.admin_role) }

  it 'removes a member' do
    buyer = create(:company_membership, company: company)

    expect(described_class.call(membership: buyer, keep_manager: true)).to be_success
    expect(Spree::CompanyMembership.exists?(buyer.id)).to be(false)
  end

  it 'refuses removing the last manager when asked to keep one' do
    result = described_class.call(membership: manager, keep_manager: true)

    expect(result).to be_failure
    expect(result.value.errors[:base]).to be_present
    expect(Spree::CompanyMembership.exists?(manager.id)).to be(true)
  end

  it 'lets staff remove the last manager' do
    expect(described_class.call(membership: manager)).to be_success
  end
end
