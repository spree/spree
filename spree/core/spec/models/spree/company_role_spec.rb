require 'spec_helper'
require Spree::Core::Engine.root.join('db/migrate/20261220100002_create_spree_company_roles').to_s

RSpec.describe Spree::CompanyRole, type: :model do
  use_record_fixtures

  let(:company) { Spree::Company.create!(name: 'Acme Corp 1') }
  let(:admin) { company.admin_role }
  let(:buyer) { company.buyer_role }

  it 'is seeded as admin and buyer on every new company' do
    expect(company.roles.pluck(:name)).to contain_exactly('admin', 'buyer')
    expect(Spree::Company.create!(
      name: 'Division 1',
      kind: 'division',
      parent: company
    ).roles.pluck(:name)).to contain_exactly('admin', 'buyer')
  end

  describe '#granted_keys' do
    it 'seeds Admin with every company key and grants what its row holds' do
      expect(admin.permissions).to match_array(Spree.permissions.grantable_keys(:company))
      expect(admin.granted_keys).to match_array(Spree.permissions.grantable_keys(:company))
    end

    it 'seeds Buyer with its keys, write implying read' do
      expect(buyer.granted_keys).to contain_exactly(
        'read_company_profile', 'read_company_addresses', 'read_company_carts', 'write_company_carts'
      )
    end

    it 'gives any role exactly its stored keys' do
      role = company.roles.create!(name: 'approver', permissions: %w[read_company_orders write_company_addresses])

      expect(role.granted_keys).to contain_exactly('read_company_orders', 'read_company_addresses', 'write_company_addresses')
    end

    it 'follows an edit to a seeded role' do
      buyer.update!(permissions: %w[read_company_profile])

      expect(buyer.reload.granted_keys).to contain_exactly('read_company_profile')
    end

    it "reaches a new company's Admin, not an existing one's" do
      existing = admin
      Spree.permissions.register_scope(:company_quotes, group: :company, resources: -> { [:company_quotes] },
                                                        audiences: %i[company])

      expect(Spree::Company.create!(name: 'Acme Corp 2').admin_role.granted_keys).to include('write_company_quotes')
      expect(existing.reload.granted_keys).not_to include('write_company_quotes')
    ensure
      Spree.permissions.unregister_scope(:company_quotes)
    end
  end

  it "seeds existing companies in the migration with today's company keys" do
    admin_keys = CreateSpreeCompanyRoles::SEEDED_ROLES['admin']

    expect(admin_keys).to match_array(Spree.permissions.grantable_keys(:company))
    expect(CreateSpreeCompanyRoles::SEEDED_ROLES['buyer']).to match_array(described_class::BUYER_PERMISSIONS)
  end

  it 'backfills again in the migration when a database without DDL transactions refuses the constraint' do
    membership = Spree::CompanyMembership.create!(customer: spree_customers(:jane), company: company, role: admin)
    migration = CreateSpreeCompanyRoles.new
    attempts = 0
    allow(migration.connection).to receive(:supports_ddl_transactions?).and_return(false)
    allow(migration).to receive(:change_column_null) do
      attempts += 1
      next unless attempts == 1

      membership.update_column(:role_id, admin.id)
      raise ActiveRecord::StatementInvalid, 'Invalid use of NULL value'
    end

    migration.suppress_messages { migration.send(:require_role, :spree_company_memberships) }

    expect(attempts).to eq(2)
    expect(membership.reload.role).to eq(buyer)
  end

  it 'refuses keys outside the company audience' do
    role = company.roles.build(name: 'sneaky', permissions: %w[write_orders read_company_profile])

    expect(role).not_to be_valid
    expect(role.errors[:permissions].join).to include('write_orders')
  end

  it 'refuses a second role with the same name in one company' do
    expect(company.roles.build(name: 'Buyer')).not_to be_valid
    expect(Spree::Company.create!(name: 'Acme Corp 3').roles.build(name: 'approver')).to be_valid
  end

  it 'keeps the names of the seeded roles, whatever their case' do
    expect(buyer.update(name: 'purchaser')).to be(false)
    expect(buyer.errors[:name]).to be_present
    expect(admin.update(name: 'Admin')).to be(false)
  end

  it 'lets any other role be renamed' do
    role = company.roles.create!(name: 'approver')

    expect(role.update(name: 'reviewer')).to be(true)
  end

  it 'finds a seeded role stored in another case instead of creating a second' do
    buyer.update_column(:name, 'Buyer')

    expect { company.seed_roles }.not_to change(described_class, :count)
    expect(company.buyer_role).to eq(buyer)
  end

  it 'cannot be deleted while a member holds it' do
    role = company.roles.create!(name: 'approver', permissions: %w[read_company_orders])
    Spree::CompanyMembership.create!(customer: spree_customers(:jane), company: company, role: role)

    expect(role.destroy).to be(false)
    expect(company.roles.exists?(role.id)).to be(true)
  end

  it 'cannot be deleted while a pending invitation holds it' do
    role = company.roles.create!(name: 'approver', permissions: %w[read_company_orders])
    Spree::CompanyInvitation.create!(email: 'colleague1@example.com', company: company, role: role)

    expect(role.destroy).to be(false)
  end

  it 'cannot be deleted while a spent invitation holds it' do
    role = company.roles.create!(name: 'approver', permissions: %w[read_company_orders])
    Spree::CompanyInvitation.create!(
      email: 'colleague2@example.com',
      company: company,
      role: role
    ).update!(revoked_at: Time.current)

    expect(role.destroy).to be(false)
  end

  it 'can be deleted when nothing holds it' do
    role = company.roles.create!(name: 'approver', permissions: %w[read_company_orders])

    expect(role.destroy).to be_truthy
  end

  it 'takes no lock to refuse a role in use' do
    role = company.roles.create!(name: 'approver', permissions: %w[read_company_orders])
    Spree::CompanyMembership.create!(customer: spree_customers(:jane), company: company, role: role)
    expect(described_class).not_to receive(:lock)

    expect(role.destroy).to be(false)
  end

  %i[memberships invitations].each do |holders|
    it "cannot be deleted when a locking read finds #{holders} an ordinary one missed" do
      role = company.roles.create!(name: 'approver', permissions: %w[read_company_orders])
      expect(described_class).to receive(:lock).with(no_args).ordered.and_call_original
      expect(role.public_send(holders)).to receive(:lock).with(no_args).ordered.
        and_return(instance_double(ActiveRecord::Relation, exists?: true))

      expect(role.destroy).to be(false)
    end
  end

  it 'cannot be given once deleted, even by someone who loaded it before' do
    role = company.roles.create!(name: 'approver', permissions: %w[read_company_orders])
    described_class.find(role.id).destroy

    expect(Spree::CompanyMembership.new(customer: spree_customers(:jane), company: company, role: role)).not_to be_valid
    expect(Spree::CompanyInvitation.new(email: 'colleague3@example.com', company: company, role: role)).not_to be_valid
  end
end
