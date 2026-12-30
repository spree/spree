require 'spec_helper'
require 'cancan/matchers'
require 'spree/testing_support/ability_helpers'

describe Spree::Ability, type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:user) do
    Spree.customer_class.new(
      email: 'customer1@example.com',
      password: 'secret123',
      first_name: 'Jane',
      last_name: 'Doe'
    )
  end
  let(:ability) { Spree::Ability.new(user) }
  let(:token) { nil }

  context 'for general resource' do
    let(:resource) { Object.new }

    context 'with admin user' do
      let(:user) { spree_admin_users(:admin) }

      it_behaves_like 'access granted'
      it_behaves_like 'index allowed'
    end
  end

  context 'for admin protected resources' do
    let(:resource) { Object.new }
    let(:resource_product) { store.products.new }
    let(:resource_user) { spree_customers(:jane) }
    let(:resource_order) { spree_orders(:empty).tap { |order| order.update!(customer: resource_user) } }

    context 'with admin user' do
      context 'admin user role' do
        let(:user) { spree_admin_users(:admin) }

        it 'is able to admin' do
          expect(ability).to be_able_to :admin, resource
          expect(ability).to be_able_to :index, resource_order
          expect(ability).to be_able_to :show, resource_product
          expect(ability).to be_able_to :create, resource_user
        end
      end

      context 'admin user class with no role rows (spree_admin? fallback)' do
        let(:user) { Spree::DummyModel.create(name: 'admin') }

        before do
          @original_admin_user_class = Spree.admin_user_class(constantize: false)
          Spree.admin_user_class = 'Spree::DummyModel'
          allow(user).to receive(:spree_admin?).and_return(true)
        end

        after { Spree.admin_user_class = @original_admin_user_class }

        it 'is able to admin' do
          expect(ability).to be_able_to :admin, resource
          expect(ability).to be_able_to :index, resource_order
          expect(ability).to be_able_to :show, resource_product
          expect(ability).to be_able_to :create, resource_user
        end
      end
    end

    context 'with customer' do
      it 'is not able to admin even with an admin role assignment' do
        user.save!
        user.spree_roles << Spree::Role.default_admin_role

        expect(Spree::Ability.new(user)).not_to be_able_to :admin, resource
      end
    end
  end

  describe 'staff permissions from catalog keys' do
    let(:admin) { Spree.admin_user_class.create!(email: 'staff@example.com', password: 'secret123') }
    let(:staff_ability) { Spree::Ability.new(admin, store: store) }

    context 'with a role granting a read key' do
      before do
        admin.role_users.create!(role: Spree::Role.create!(name: 'viewer', permissions: %w[read_orders], resource: store))
      end

      it 'grants read and admin on the resource subjects' do
        expect(staff_ability).to be_able_to :read, Spree::Order.new
        expect(staff_ability).to be_able_to :admin, Spree::Order.new
        expect(staff_ability).not_to be_able_to :update, Spree::Order.new
      end

      it 'does not grant other resources' do
        expect(staff_ability).not_to be_able_to :read, store.products.new
      end

      it 'reports the expanded permission keys' do
        expect(staff_ability.permission_keys).to eq(%w[read_orders])
      end
    end

    context 'with a role granting a write key' do
      before do
        admin.role_users.create!(role: Spree::Role.create!(name: 'manager', permissions: %w[write_orders], resource: store))
      end

      it 'grants manage on the resource subjects' do
        expect(staff_ability).to be_able_to :manage, Spree::Order.new
        expect(staff_ability).to be_able_to :read, Spree::Order.new
      end

      it 'reports write and implied read keys' do
        expect(staff_ability.permission_keys).to eq(%w[read_orders write_orders])
      end
    end

    context 'with multiple roles' do
      before do
        admin.role_users.create!(role: Spree::Role.create!(name: 'support', permissions: %w[read_orders], resource: store))
        admin.role_users.create!(role: Spree::Role.create!(name: 'merch', permissions: %w[write_products], resource: store))
      end

      it 'combines keys from all roles' do
        expect(staff_ability).to be_able_to :read, Spree::Order.new
        expect(staff_ability).to be_able_to :manage, store.products.new
        expect(staff_ability).not_to be_able_to :update, Spree::Order.new
      end
    end

    context 'with a role granting no keys' do
      before do
        admin.role_users.create!(role: Spree::Role.create!(name: 'empty', resource: store))
      end

      it 'grants only the staff baseline' do
        expect(staff_ability).not_to be_able_to :read, Spree::Order.new
        expect(staff_ability).not_to be_able_to :manage, store.products.new
        expect(staff_ability).to be_able_to :read, Spree::Country.new
        expect(staff_ability).to be_able_to :read, Spree::State.new
        expect(staff_ability).to be_able_to :read, store
      end

      it "reads only this store's markets and channels" do
        other_store = spree_stores(:other)

        expect(staff_ability).to be_able_to :read, Spree::Market.new(
          countries: [Spree::Country.by_iso('FR')],
          name: 'Market 1',
          currency: 'USD',
          default_locale: 'en',
          store: store
        )
        expect(staff_ability).to be_able_to :read, Spree::Channel.new(name: 'Channel 1', code: 'channel-1', store: store)
        expect(staff_ability).not_to be_able_to :update, Spree::Market.new(
          countries: [Spree::Country.by_iso('DE')],
          name: 'Market 2',
          currency: 'USD',
          default_locale: 'en',
          store: store
        )
        expect(staff_ability).not_to be_able_to :read, Spree::Market.new(
          countries: [Spree::Country.by_iso('IT')],
          name: 'Market 3',
          currency: 'USD',
          default_locale: 'en',
          store: other_store
        )
        expect(staff_ability).not_to be_able_to :read, Spree::Channel.new(
          name: 'Channel 2',
          code: 'channel-2',
          store: other_store
        )
      end
    end

    context 'with the admin role' do
      before do
        admin.role_users.create!(role: Spree::Role.default_admin_role(store))
      end

      it 'grants everything and reports every key staff may hold' do
        expect(staff_ability).to be_able_to :manage, :all
        expect(staff_ability.permission_keys).to eq(Spree.permissions.grantable_keys(:store))
      end

      # `can :manage, :all` really does cover everything, but the reported
      # keys drive the dashboard's pickers — and offering a key only another
      # audience may hold builds a role that refuses to save.
      it 'leaves out the keys only another audience may hold' do
        expect(staff_ability.permission_keys).not_to include('read_seller_profile', 'read_seller_earnings')
      end

      # A host whose store admins do not operate the installation runs upgrade
      # steps from the command line only.
      it 'withholds maintenance tasks when the installation turns them off' do
        allow(Spree::Config).to receive(:maintenance_tasks_dashboard_enabled).and_return(false)

        expect(staff_ability).not_to be_able_to :read, Spree::MaintenanceTaskRun
        expect(staff_ability).not_to be_able_to :read, :maintenance_task
        expect(staff_ability.permission_keys).not_to include('read_maintenance_tasks', 'write_maintenance_tasks')
        expect(staff_ability).to be_able_to :manage, Spree::Order
      end
    end

    context 'with overlapping keys across roles' do
      before do
        admin.role_users.create!(role: Spree::Role.create!(name: 'viewer', permissions: %w[read_orders], resource: store))
        admin.role_users.create!(role: Spree::Role.create!(
          name: 'manager',
          permissions: %w[write_orders read_orders],
          resource: store
        ))
      end

      it 'deduplicates into one expanded key set' do
        expect(staff_ability.permission_keys).to eq(%w[read_orders write_orders])
        expect(staff_ability).to be_able_to :manage, Spree::Order.new
      end
    end

    context 'with roles held on different stores' do
      let(:store_b) { spree_stores(:other) }

      before do
        admin.role_users.create!(role: Spree::Role.create!(name: 'a_orders', permissions: %w[write_orders], resource: store))
        admin.role_users.create!(role: Spree::Role.create!(
          name: 'b_products',
          permissions: %w[write_products],
          resource: store_b
        ))
      end

      it 'activates only the current store assignments' do
        expect(staff_ability).to be_able_to :manage, Spree::Order.new
        expect(staff_ability).not_to be_able_to :read, store.products.new
        expect(staff_ability.permission_keys).to eq(%w[read_orders write_orders])
      end

      it 'flips with the store context' do
        ability_b = Spree::Ability.new(admin, store: store_b)

        expect(ability_b).to be_able_to :manage, store.products.new
        expect(ability_b).not_to be_able_to :read, Spree::Order.new
        expect(ability_b.permission_keys).to eq(%w[read_products write_products])
      end
    end

    context 'with carts' do
      let(:seller) { spree_sellers(:northwind) }

      it 'lets staff who read orders read them' do
        admin.role_users.create!(role: Spree::Role.create!(name: 'viewer', permissions: %w[read_orders], resource: store))

        expect(staff_ability).to be_able_to :read, Spree::Cart.new
      end

      it 'withholds them from a seller, whatever orders keys the seller holds' do
        seller.add_user(admin, Spree::Role.create!(
                                 name: 'Seller orders',
                                 resource: seller,
                                 permissions: %w[read_orders write_orders]
                               ))
        seller_ability = Spree::Ability.new(admin, store: store, resource: seller)
        spree_carts(:empty)

        expect(seller_ability).to be_able_to :manage, Spree::Order.new
        expect(seller_ability).not_to be_able_to :read, Spree::Cart.new
        expect(Spree::Cart.accessible_by(seller_ability)).to be_empty
      end
    end

    # A non-store resource stands in for a marketplace seller until the Seller
    # model lands: what matters is that the role is owned by something other
    # than the store, on the store's own turf.
    context 'with a role held on a non-store resource' do
      let(:panel) { Spree::CustomerGroup.create!(name: 'Customer Group 1') }

      before do
        # Open orders to the stand-in's audience, as the catalog opens it to
        # marketplace sellers.
        Spree.permissions.register_scope(
          :orders, group: :orders, audiences: %i[customer_group], resources: -> { [Spree::Order] }
        )
        admin.role_users.create!(
          role: Spree::Role.create!(name: 'panel_orders', permissions: %w[write_orders], resource: panel)
        )
      end

      after { Spree.permissions.reset! }

      it 'is invisible to the store ability' do
        expect(staff_ability).not_to be_able_to :read, Spree::Order.new
        expect(staff_ability.permission_keys).to be_empty
      end

      # Capability, not tenancy: the grant is on the model class, as it is for
      # a store admin. Which orders the panel may touch is decided by
      # scope-fetching in its controllers, never here.
      it 'activates when the ability is built for that resource' do
        panel_ability = Spree::Ability.new(admin, store: store, resource: panel)

        expect(panel_ability).to be_able_to :manage, Spree::Order.new
        expect(panel_ability.permission_keys).to eq(%w[read_orders write_orders])
      end

      it 'grants only keys the role\'s audience may hold' do
        role = Spree::Role.find_by(name: 'panel_orders')
        role.update_column(:permissions, %w[write_orders write_settings])

        panel_ability = Spree::Ability.new(admin, store: store, resource: panel)

        expect(panel_ability.permission_keys).to eq(%w[read_orders write_orders])
        expect(panel_ability).not_to be_able_to :read, Spree::TaxCategory.new
      end

      it 'reads only the store it operates under' do
        other_store = spree_stores(:other)
        panel_ability = Spree::Ability.new(admin, store: store, resource: panel)

        expect(panel_ability).to be_able_to :read, store
        expect(panel_ability).not_to be_able_to :read, other_store
      end

      it 'does not carry the store admin role onto the resource' do
        admin.role_users.create!(role: Spree::Role.default_admin_role(store))
        panel_ability = Spree::Ability.new(admin, store: store, resource: panel)

        expect(panel_ability).not_to be_able_to :manage, :all
        expect(panel_ability.permission_keys).to eq(%w[read_orders write_orders])
      end
    end

    context 'as admin on one store and limited staff on another' do
      let(:store_b) { spree_stores(:other) }

      before do
        admin.role_users.create!(role: Spree::Role.default_admin_role(store))
        admin.role_users.create!(role: Spree::Role.create!(name: 'b_viewer', permissions: %w[read_orders], resource: store_b))
      end

      it 'does not leak admin authority into the limited store' do
        expect(staff_ability).to be_able_to :manage, :all

        ability_b = Spree::Ability.new(admin, store: store_b)
        expect(ability_b).not_to be_able_to :manage, :all
        expect(ability_b).not_to be_able_to :update, Spree::Order.new
        expect(ability_b.permission_keys).to eq(%w[read_orders])
      end
    end

    # A marketplace seller's staff hold roles owned by the seller. Store-admin
    # authority must come only from the store's own roles, or a seller picker
    # would inherit the whole store — including, for an `admin`-named seller
    # role, full access.
    context 'with an assignment scoped to a non-store resource' do
      let(:seller_like) { Spree::DummyModel.create!(name: 'Seller A') }

      before do
        Spree.permissions.register_scope(
          :products, group: :catalog, audiences: %i[dummy_model], resources: -> { [Spree::Product] }
        )
      end

      after { Spree.permissions.reset! }

      it 'grants nothing in the store admin' do
        admin.role_users.create!(
          role: Spree::Role.create!(name: 'seller_catalog', permissions: %w[write_products], resource: seller_like)
        )

        expect(staff_ability).not_to be_able_to :manage, store.products.new
        expect(staff_ability).not_to be_able_to :read, store.products.new
        expect(staff_ability.permission_keys).to eq([])
      end

      it 'does not confer full access through an admin-named role' do
        admin.role_users.create!(role: Spree::Role.default_admin_role(seller_like))

        expect(staff_ability).not_to be_able_to :manage, :all
        expect(staff_ability.permission_keys).to eq([])
      end
    end

    context 'with stale keys the catalog no longer knows' do
      before do
        role = Spree::Role.create!(resource: @default_store, name: 'stale', permissions: %w[read_orders])
        role.update_column(:permissions, %w[read_orders write_bogus])
        admin.role_users.create!(role: role)
      end

      it 'activates the known keys and drops the rest' do
        expect(staff_ability).to be_able_to :read, Spree::Order.new
        expect(staff_ability.permission_keys).to eq(%w[read_orders])
      end
    end
  end

  describe 'shared customer/admin user class' do
    # The install generator falls back to `user_class` for the admin user class
    # when a host provides only one — persisted customers are then admin-class
    # principals and resolve staff roles like any admin user.
    around do |example|
      original = Spree.admin_user_class(constantize: false)
      Spree.admin_user_class = Spree.customer_class.to_s
      example.run
    ensure
      Spree.admin_user_class = original
    end

    it 'grants nothing to customers holding no roles' do
      customer = spree_customers(:jane)
      shared_ability = Spree::Ability.new(customer, store: store)

      expect(shared_ability).not_to be_able_to :manage, Spree::Order.new
      expect(shared_ability.permission_keys).to eq([])
    end

    it 'resolves staff roles for persisted customers' do
      manager = spree_customers(:jane)
      manager.role_users.create!(
        role: Spree::Role.create!(name: 'shared_manager', permissions: %w[write_orders], resource: store)
      )
      shared_ability = Spree::Ability.new(manager, store: store)

      expect(shared_ability).to be_able_to :manage, Spree::Order.new
    end
  end

  context 'as a customer or guest principal' do
    it 'has no rules at all — the Store API authorizes by ownership scoping' do
      customer_ability = Spree::Ability.new(spree_customers(:jane))
      guest_ability = Spree::Ability.new(nil)

      [customer_ability, guest_ability].each do |ability|
        expect(ability).not_to be_able_to :read, store.products.new
        expect(ability).not_to be_able_to :create, Spree::Order
        expect(ability.permission_keys).to eq([])
      end
    end
  end
end
