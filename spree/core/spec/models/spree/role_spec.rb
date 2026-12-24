require 'spec_helper'

describe Spree::Role do
  use_record_fixtures

  let(:role) { Spree::Role.create!(name: 'Role 1', resource: @default_store) }
  let(:user) { spree_customers(:jane) }
  # A non-store resource stands in for a marketplace seller until that model
  # lands: what matters is that the role is owned by something else.
  let(:seller_like) { Spree::CustomerGroup.create!(name: 'Customer Group 1') }

  describe '.default_admin_role' do
    it 'returns the admin role, seeded immutable' do
      admin_role = Spree::Role.default_admin_role(@default_store)

      expect(admin_role.name).to eq('admin')
      expect(admin_role.read_attribute(:mutable)).to be false
    end

    # Names are unique per owner, so another resource may legitimately call a
    # role "admin" — it must never be mistaken for the store super-role.
    it 'ignores a same-named role owned by something else' do
      foreign_admin = Spree::Role.create!(name: 'admin', resource: seller_like)

      admin_role = Spree::Role.default_admin_role(@default_store)

      expect(admin_role).not_to eq(foreign_admin)
      expect(admin_role).to be_staff
      expect(foreign_admin).not_to be_admin
      expect(foreign_admin).to be_mutable

      foreign_admin.name = 'renamed'
      expect(foreign_admin).to be_valid
    end

    # "admin" means everything in *this* store, so it cannot be one shared row.
    it 'gives each store its own' do
      other_store = spree_stores(:other)

      first = Spree::Role.default_admin_role(@default_store)
      second = Spree::Role.default_admin_role(other_store)

      expect(second).not_to eq(first)
      expect(second.resource).to eq(other_store)
    end
  end

  describe '#permissions' do
    it 'normalizes to a unique array of present strings' do
      role = Spree::Role.new(
        name: 'Role 3',
        resource: @default_store,
        permissions: [:read_orders, 'read_orders', '', nil, 'write_products']
      )

      expect(role.permissions).to eq(%w[read_orders write_products])
    end

    it 'reads NULL column values as an empty array' do
      role = Spree::Role.create!(name: 'Role 4', resource: @default_store)
      role.update_column(:permissions, nil)

      expect(role.reload.permissions).to eq([])
    end

    it 'rejects unknown catalog keys' do
      role = Spree::Role.new(name: 'Role 5', resource: @default_store, permissions: %w[read_orders write_bogus])

      expect(role).not_to be_valid
      expect(role.errors[:permissions].join).to include('write_bogus')
    end

    it 'rejects stored aliases' do
      expect(Spree::Role.new(name: 'Role 6', resource: @default_store, permissions: %w[write_all])).not_to be_valid
    end

    # Team management had no key of its own before `seller_team`, so a seller
    # role saved then keeps it through the profile key.
    context 'on a seller role' do
      let(:seller) { spree_sellers(:newcomer) }

      it 'implies the team key from the matching profile key' do
        expect(Spree::Role.create!(name: 'Role 7', resource: seller, permissions: %w[write_seller_profile]).granted_keys).
          to include('write_seller_team', 'read_seller_team')
        expect(Spree::Role.create!(name: 'Role 8', resource: seller, permissions: %w[read_seller_profile]).granted_keys).
          to contain_exactly('read_seller_profile', 'read_seller_team')
      end

      it 'implies nothing without a profile key' do
        expect(Spree::Role.create!(
          name: 'Role 9',
          resource: seller,
          permissions: %w[read_products]
        ).granted_keys).to eq(%w[read_products])
      end

      it 'keeps the stored permissions as saved' do
        role = Spree::Role.create!(name: 'Role 10', resource: seller, permissions: %w[read_seller_profile])

        expect(role.permissions).to eq(%w[read_seller_profile])
      end

      it 'grants the implied key through the ability' do
        user = Spree.admin_user_class.create!(email: 'seller-admin@example.com', password: 'secret123')
        seller.add_user(user, Spree::Role.create!(name: 'Role 11', resource: seller, permissions: %w[read_seller_profile]))

        ability = Spree::Ability.new(user, resource: seller)

        expect(ability).to be_can(:read, :seller_team)
        expect(ability).not_to be_can(:manage, :seller_team)
      end
    end
  end

  describe '#owner?' do
    let(:seller) { spree_sellers(:newcomer) }

    it "is true for a seller's admin role" do
      expect(Spree::Role.default_admin_role(seller)).to be_owner
    end

    it 'is false for any other seller role' do
      expect(Spree::Role.create!(name: 'Manager', resource: seller)).not_to be_owner
    end

    it "is false for the store's admin role" do
      expect(Spree::Role.default_admin_role(@default_store)).not_to be_owner
    end

    it 'does not make a seller role a staff admin' do
      expect(Spree::Role.default_admin_role(seller)).not_to be_admin
    end
  end

  describe '#resource' do
    it 'reads its audience from the owning resource' do
      expect(Spree::Role.new(name: 'Role 13', resource: @default_store).audience).to eq(:store)
      expect(Spree::Role.new(name: 'Role 14', resource: @default_store)).to be_staff
      expect(Spree::Role.new(name: 'Role 15', resource: seller_like).audience).to eq(:customer_group)
      expect(Spree::Role.new(name: 'Role 16', resource: seller_like)).not_to be_staff
    end

    it 'cannot be changed once the role exists' do
      role = Spree::Role.create!(name: 'Role 17', resource: @default_store)
      role.resource = spree_stores(:other)

      expect(role).not_to be_valid
      expect(role.errors[:resource]).to be_present
    end

    it 'allows the same name under a different owner' do
      Spree::Role.create!(name: 'Manager', resource: @default_store)

      expect(Spree::Role.new(name: 'Manager', resource: seller_like)).to be_valid
      expect(Spree::Role.new(name: 'Manager', resource: spree_stores(:other))).to be_valid
    end

    it 'scopes roles to their owner' do
      staff_role = Spree::Role.create!(name: 'Role 21', resource: @default_store)
      other_role = Spree::Role.create!(name: 'Role 22', resource: seller_like)

      expect(Spree::Role.for_resource(@default_store)).to include(staff_role)
      expect(Spree::Role.for_resource(@default_store)).not_to include(other_role)
      expect(Spree::Role.for_resource(seller_like)).to eq([other_role])
    end
  end

  describe 'resource-bounded permissions' do
    before do
      Spree.permissions.register_scope(
        :products, group: :catalog, audiences: %i[customer_group], resources: -> { [Spree::Product] }
      )
    end

    after { Spree.permissions.reset! }

    it 'allows a non-store role to hold keys its audience is granted' do
      expect(Spree::Role.new(name: 'Role 23', resource: seller_like, permissions: %w[write_products])).to be_valid
    end

    it 'refuses keys its audience is not granted' do
      role = Spree::Role.new(name: 'Role 24', resource: seller_like, permissions: %w[write_products write_settings])

      expect(role).not_to be_valid
      expect(role.errors[:permissions].join).to include('write_settings')
      expect(role.errors[:permissions].join).not_to include('write_products')
    end

    it 'allows a store role every key its own audience is granted' do
      expect(Spree::Role.new(name: 'Role 25', resource: @default_store, permissions: %w[write_settings write_staff])).to be_valid
    end

    # The catalog carries resources only another audience can use. A store
    # role holding one would be granted its subjects at activation without
    # ever holding the staff key that covers them.
    it 'refuses a store role the keys only another audience may hold' do
      Spree.permissions.register_scope(
        :their_own_thing, group: :seller, audiences: %i[customer_group], resources: -> { [Spree::Product] }
      )

      role = Spree::Role.new(name: 'Role 26', resource: @default_store, permissions: %w[write_settings write_their_own_thing])

      expect(role).not_to be_valid
      expect(role.errors[:permissions].join).to include('write_their_own_thing')
    end
  end

  describe 'admin role protection' do
    let(:admin_role) { Spree::Role.default_admin_role }

    it 'cannot be renamed' do
      admin_role.name = 'renamed'

      expect(admin_role).not_to be_valid
      expect(admin_role.errors[:name]).to be_present
    end

    it 'cannot change permissions' do
      admin_role.permissions = %w[read_orders]

      expect(admin_role).not_to be_valid
    end

    it 'cannot be destroyed' do
      expect(admin_role.destroy).to be false
      expect(admin_role.errors[:base]).to be_present
    end

    it 'stays protected by name even if the mutable flag is stale' do
      admin_role.update_column(:mutable, true)

      expect(admin_role.reload.mutable?).to be false
      expect(admin_role.destroy).to be false
    end
  end

  describe 'host-locked roles' do
    let(:locked_role) do
      Spree::Role.create!(
        resource: @default_store,
        name: 'compliance',
        mutable: false,
        permissions: %w[read_orders]
      )
    end

    it 'cannot be renamed' do
      locked_role.name = 'renamed'

      expect(locked_role).not_to be_valid
    end

    it 'cannot change its description' do
      locked_role.description = 'edited'

      expect(locked_role).not_to be_valid
    end

    it 'cannot change permissions' do
      locked_role.permissions = %w[write_orders]

      expect(locked_role).not_to be_valid
    end

    it 'cannot be destroyed' do
      expect(locked_role.destroy).to be false
    end
  end

  describe 'mutable roles' do
    it 'can be renamed and re-permissioned' do
      role = Spree::Role.create!(resource: @default_store, name: 'support', permissions: %w[read_orders])

      expect(role.update(name: 'helpdesk', permissions: %w[read_orders read_customers])).to be true
    end
  end

  describe '#can_be_deleted?' do
    it 'is true for an unreferenced mutable role' do
      expect(Spree::Role.create!(resource: @default_store, name: 'support').can_be_deleted?).to be true
    end

    it 'is false while staff hold the role' do
      user.spree_roles << role

      expect(role.can_be_deleted?).to be false
      expect(role.destroy).to be false
    end

    it 'is false while a pending invitation references the role' do
      role = Spree::Role.create!(resource: @default_store, name: 'support')
      Spree::Invitation.create!(email: 'invitee1@example.com', inviter: spree_admin_users(:admin), role: role)

      expect(role.can_be_deleted?).to be false
    end
  end
end
