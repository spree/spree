require 'spec_helper'

RSpec.describe Spree::CompanyRole, type: :model do
  let(:company) { create(:company) }
  let(:admin) { company.admin_role }
  let(:buyer) { company.buyer_role }

  it 'is seeded as admin and buyer on every new company' do
    expect(company.roles.pluck(:name)).to contain_exactly('admin', 'buyer')
    expect(create(:company_division, parent: company).roles.pluck(:name)).to contain_exactly('admin', 'buyer')
  end

  describe '#granted_keys' do
    it 'gives Admin every company key' do
      expect(admin.granted_keys).to match_array(Spree.permissions.grantable_keys(:company))
    end

    it 'gives Buyer its fixed keys, write implying read' do
      expect(buyer.granted_keys).to contain_exactly(
        'read_company_profile', 'read_company_addresses', 'read_company_carts', 'write_company_carts'
      )
    end

    it 'gives a custom role exactly its stored keys' do
      role = company.roles.create!(name: 'approver', permissions: %w[read_company_orders write_company_addresses])

      expect(role.granted_keys).to contain_exactly('read_company_orders', 'read_company_addresses', 'write_company_addresses')
      expect(role).not_to be_built_in
    end

    context 'with a company scope registered later' do
      around do |example|
        Spree.permissions.register_scope(:company_quotes, group: :company, resources: -> { [:company_quotes] },
                                                          audiences: %i[company])
        example.run
      ensure
        Spree.permissions.unregister_scope(:company_quotes)
      end

      it 'reaches Admin with no data change and not Buyer' do
        expect(admin.granted_keys).to include('write_company_quotes')
        expect(buyer.granted_keys).not_to include('read_company_quotes')
      end
    end
  end

  it 'refuses keys outside the company audience' do
    role = company.roles.build(name: 'sneaky', permissions: %w[write_orders read_company_profile])

    expect(role).not_to be_valid
    expect(role.errors[:permissions].join).to include('write_orders')
  end

  it 'refuses a second role with the same name in one company' do
    expect(company.roles.build(name: 'Buyer')).not_to be_valid
    expect(create(:company).roles.build(name: 'approver')).to be_valid
  end

  describe 'built-in roles' do
    it 'cannot be renamed or edited' do
      expect(buyer.update(name: 'purchaser')).to be(false)
      expect(admin.update(permissions: %w[read_company_profile])).to be(false)
    end

    it 'cannot be deleted' do
      expect(buyer.destroy).to be(false)
      expect(buyer.errors[:base]).to be_present
    end
  end

  it 'cannot be deleted while a member holds it' do
    role = company.roles.create!(name: 'approver', permissions: %w[read_company_orders])
    create(:company_membership, company: company, role: role)

    expect(role.destroy).to be(false)
    expect(company.roles.exists?(role.id)).to be(true)
  end

  it 'cannot be deleted while a pending invitation holds it' do
    role = company.roles.create!(name: 'approver', permissions: %w[read_company_orders])
    create(:company_invitation, company: company, role: role)

    expect(role.destroy).to be(false)
  end

  it 'cannot be deleted while a spent invitation holds it' do
    role = company.roles.create!(name: 'approver', permissions: %w[read_company_orders])
    create(:company_invitation, company: company, role: role).update!(revoked_at: Time.current)

    expect(role.destroy).to be(false)
  end

  it 'can be deleted when nothing holds it' do
    role = company.roles.create!(name: 'approver', permissions: %w[read_company_orders])

    expect(role.destroy).to be_truthy
  end
end
