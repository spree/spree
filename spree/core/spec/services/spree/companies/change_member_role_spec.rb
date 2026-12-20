require 'spec_helper'

RSpec.describe Spree::Companies::ChangeMemberRole do
  let(:company) { create(:company) }
  let!(:manager) { create(:company_membership, company: company, role: company.admin_role) }

  it 'gives a member another of the company roles' do
    buyer = create(:company_membership, company: company)

    expect(described_class.call(membership: buyer, role: company.admin_role, keep_manager: true)).to be_success
    expect(buyer.reload.role).to eq(company.admin_role)
  end

  it "refuses another company's role" do
    result = described_class.call(membership: manager, role: create(:company).admin_role)

    expect(result).to be_failure
    expect(result.value.errors[:role]).to be_present
  end

  it 'refuses demoting the last manager when asked to keep one' do
    result = described_class.call(membership: manager, role: company.buyer_role, keep_manager: true)

    expect(result).to be_failure
    expect(manager.reload.role).to eq(company.admin_role)
  end

  it 'lets staff demote the last manager' do
    expect(described_class.call(membership: manager, role: company.buyer_role)).to be_success
  end
end
