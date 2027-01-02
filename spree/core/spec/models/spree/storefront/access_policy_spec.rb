require 'spec_helper'

RSpec.describe Spree::Storefront::AccessPolicy, type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:user) { spree_customers(:jane) }
  let(:policy) { described_class.new(user: user, store: store) }
  let(:guest_policy) { described_class.new(user: nil, store: store) }

  describe '#readable? / #writable? for carts and orders' do
    context 'with an owned order' do
      let(:order) { Spree::Order.new(customer: user) }

      it 'allows the owner' do
        expect(policy.readable?(order)).to be true
      end

      it 'denies other users' do
        other_policy = described_class.new(user: spree_customers(:sam), store: store)
        expect(other_policy.readable?(order)).to be false
      end
    end

    context 'with a guest-token order' do
      let(:order) { Spree::Order.new(customer: nil, token: 'secret') }

      it 'allows the token bearer' do
        expect(guest_policy.readable?(order, token: 'secret')).to be true
      end

      it 'denies a wrong token' do
        expect(guest_policy.readable?(order, token: 'wrong')).to be false
      end

      it 'denies a missing token' do
        expect(guest_policy.readable?(order)).to be false
      end
    end

    context 'with a guest cart a customer adopted' do
      let(:cart) { Spree::Cart.new(currency: 'USD', customer: user, token: 'secret') }
      let(:order) { Spree::Order.new(customer: user, token: 'secret') }

      it 'no longer accepts the token alone' do
        expect(guest_policy.readable?(cart, token: 'secret')).to be false
        expect(guest_policy.writable?(cart, token: 'secret')).to be false
        expect(guest_policy.readable?(order, token: 'secret')).to be false
      end

      it 'does not open it to another customer holding the token' do
        other_policy = described_class.new(user: spree_customers(:sam), store: store)
        expect(other_policy.readable?(cart, token: 'secret')).to be false
      end

      it 'asks a caller holding the token without signing in to sign in' do
        expect(guest_policy.sign_in_required?(cart, token: 'secret')).to be true
        expect(guest_policy.sign_in_required?(cart, token: 'wrong')).to be false
        expect(described_class.new(user: spree_customers(:sam), store: store).sign_in_required?(cart, token: 'secret')).to be false
      end

      it 'keeps working for a guest whose order was linked to an account after placement' do
        guest_cart = spree_carts(:empty).tap { |cart| cart.update!(customer: nil) }
        order = spree_orders(:placed).tap { |order| order.update!(customer: user, cart: guest_cart) }

        expect(guest_policy.readable?(order, token: order.token)).to be true
        expect(guest_policy.sign_in_required?(order, token: order.token)).to be false
        expect(guest_policy.scope(store.orders.complete, token: order.token)).to contain_exactly(order)
      end

      it 'stays closed for an order whose cart the customer adopted' do
        adopted_cart = spree_carts(:empty).tap { |cart| cart.update!(customer: user) }
        order = spree_orders(:placed).tap { |order| order.update!(customer: user, cart: adopted_cart) }

        expect(guest_policy.readable?(order, token: order.token)).to be false
        expect(guest_policy.scope(store.orders.complete, token: order.token)).to be_empty
      end

      it 'stays closed after staff detach the customer from the order' do
        adopted_cart = spree_carts(:empty).tap { |cart| cart.update!(customer: user) }
        order = spree_orders(:placed).tap { |order| order.update!(customer: user, cart: adopted_cart) }
        order.update_columns(customer_id: nil)

        expect(guest_policy.readable?(order.reload, token: order.token)).to be false
        expect(guest_policy.scope(store.orders.complete, token: order.token)).to be_empty
      end

      it 'stays closed when the customer was deleted' do
        orphaned_cart = Spree::Cart.new(currency: 'USD', customer: nil, token: 'secret')
        orphaned_cart.customer_id = 0
        expect(guest_policy.readable?(orphaned_cart, token: 'secret')).to be false
      end
    end

    context 'with a tokenless purchase' do
      let(:order) { Spree::Order.new(customer: nil, token: nil) }

      it 'never matches, even on a nil token' do
        expect(guest_policy.readable?(order, token: nil)).to be false
      end
    end

    it 'covers carts the same way' do
      cart = Spree::Cart.new(currency: 'USD', customer: user)
      expect(policy.readable?(cart)).to be true
      expect(guest_policy.readable?(cart)).to be false
    end

    describe 'writes' do
      let(:order) { Spree::Order.new(customer: user) }

      it 'allows the owner while incomplete' do
        allow(order).to receive(:completed?).and_return(false)
        expect(policy.writable?(order)).to be true
      end

      it 'denies once completed' do
        allow(order).to receive(:completed?).and_return(true)
        expect(policy.writable?(order)).to be false
      end

      it 'allows the token bearer while incomplete' do
        guest_order = Spree::Order.new(customer: nil, token: 'secret')
        allow(guest_order).to receive(:completed?).and_return(false)
        expect(guest_policy.writable?(guest_order, token: 'secret')).to be true
      end
    end
  end

  describe '#readable? / #writable? ownership default' do
    let(:own_wishlist) { Spree::Wishlist.new(name: 'Wishlist 1', customer: user) }
    let(:other_wishlist) { Spree::Wishlist.new(name: 'Wishlist 2', customer: spree_customers(:sam)) }

    it 'allows the owner, read and write' do
      expect(policy.readable?(own_wishlist)).to be true
      expect(policy.writable?(own_wishlist)).to be true
    end

    it 'denies other users' do
      expect(policy.readable?(other_wishlist)).to be false
      expect(policy.writable?(other_wishlist)).to be false
    end

    it 'denies guests everything' do
      expect(guest_policy.readable?(own_wishlist)).to be false
      expect(guest_policy.writable?(own_wishlist)).to be false
    end

    it 'denies unowned records to everyone' do
      unowned = Spree::Address.new(
        first_name: 'John',
        last_name: 'Doe',
        address1: '1 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: nil
      )
      expect(policy.readable?(unowned)).to be false
      expect(guest_policy.readable?(unowned)).to be false
    end

    it 'fails closed for records with no customer_id column' do
      # WishedItem has no ownership column — it is authorized through its
      # parent wishlist, never directly. The bare policy denies it.
      item = Spree::WishlistItem.new(
        variant: spree_variants(:shirt),
        wishlist: Spree::Wishlist.create!(customer: spree_customers(:jane), name: 'Wishlist 3')
      )
      expect(item).not_to respond_to(:customer_id)
      expect(policy.readable?(item)).to be false
    end
  end

  describe '#scope' do
    context 'for orders (token semantics)' do
      let!(:own_order) { spree_orders(:placed).tap { |order| order.update!(customer: user) } }
      let!(:other_order) { spree_orders(:other_placed).tap { |order| order.update!(customer: nil) } }

      it 'returns only the customer''s orders for an authenticated user' do
        expect(policy.scope(store.orders.complete)).to contain_exactly(own_order)
      end

      it 'returns the token''s order for a guest' do
        scope = guest_policy.scope(store.orders.complete, token: other_order.token)
        expect(scope).to contain_exactly(other_order)
      end

      it 'returns nothing for a guest without a token' do
        expect(guest_policy.scope(store.orders.complete)).to be_empty
      end

      it 'returns nothing for the token of an order a customer holds' do
        expect(guest_policy.scope(store.orders.complete, token: own_order.token)).to be_empty
      end
    end

    context 'for any other resource (ownership default)' do
      let!(:own_wishlist) { Spree::Wishlist.create!(name: 'Wishlist 4', customer: user, store: store) }
      let!(:other_wishlist) { Spree::Wishlist.create!(name: 'Wishlist 5', customer: spree_customers(:sam), store: store) }

      it 'returns only the caller''s records' do
        expect(policy.scope(Spree::Wishlist.for_store(store))).to contain_exactly(own_wishlist)
      end

      it 'returns nothing for guests' do
        expect(guest_policy.scope(Spree::Wishlist.for_store(store))).to be_empty
      end
    end
  end

  describe 'company permissions' do
    let(:user) { spree_customers(:sam) }
    let(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }
    let(:division) { Spree::Company.create!(name: 'Division 1', kind: 'division', store: store, parent: company) }

    def join(node, role)
      Spree::CompanyMembership.create!(company: node, customer: user, role: role)
    end

    it 'grants nothing without standing' do
      expect(policy.permitted?('read_company_profile', on: company)).to be(false)
      expect(guest_policy.permitted?('read_company_profile', on: company)).to be(false)
      expect(policy.readable?(company)).to be(false)
    end

    it "answers from the caller's role" do
      join(company, company.buyer_role)

      expect(policy.permitted?('write_company_carts', on: company)).to be(true)
      expect(policy.permitted?('write_company_members', on: company)).to be(false)
      expect(policy.readable?(company)).to be(true)
      expect(policy.writable?(company)).to be(false)
    end

    it 'reaches down the tree and unions memberships' do
      join(company, company.admin_role)
      join(division, division.buyer_role)

      expect(policy.permitted?('write_company_members', on: division)).to be(true)
      expect(policy.permission_keys(on: division)).to include('write_company_carts', 'read_company_orders')
    end

    it 'does not reach up the tree' do
      join(division, division.admin_role)

      expect(policy.permitted?('read_company_profile', on: company)).to be(false)
    end

    it 'answers every company from a fixed number of queries' do
      join(company, company.admin_role)
      nodes = [company, division, Spree::Company.create!(name: 'Division 2', kind: 'division', store: store, parent: division)]
      policy.permission_keys(on: nodes.first)

      queries = 0
      counter = ->(*, payload) { queries += 1 unless payload[:name] == 'SCHEMA' }
      ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') do
        nodes.each { |node| policy.permission_keys(on: node) }
      end

      expect(queries).to eq(0)
    end

    describe '#grantable_role?' do
      it 'allows a role whose keys the caller holds, of that company only' do
        join(company, company.admin_role)

        expect(policy.grantable_role?(company.admin_role, on: company)).to be(true)
        expect(policy.grantable_role?(division.admin_role, on: company)).to be(false)
      end

      it 'refuses a role holding a key the caller lacks' do
        manager = company.roles.create!(name: 'member manager', permissions: %w[write_company_members])
        join(company, manager)

        expect(policy.grantable_role?(company.buyer_role, on: company)).to be(false)
        expect(policy.grantable_role?(company.admin_role, on: company)).to be(false)
        expect(policy.grantable_role?(manager, on: company)).to be(true)
      end
    end

    describe '#can_change_member? and #can_remove_member?' do
      let(:other) do
        Spree::CompanyMembership.create!(
          customer: spree_customers(:jane),
          company: company,
          role: company.admin_role
        )
      end

      it 'needs the members key and every key the member holds' do
        manager = company.roles.create!(name: 'member manager', permissions: %w[write_company_members])
        join(company, manager)
        peer = Spree::CompanyMembership.create!(customer: spree_customers(:ana), company: company, role: manager)

        expect(policy.can_remove_member?(other)).to be(false)
        expect(policy.can_change_member?(other, to: manager)).to be(false)
        expect(policy.can_remove_member?(peer)).to be(true)
        expect(policy.can_change_member?(peer, to: manager)).to be(true)
        expect(policy.can_change_member?(peer, to: company.admin_role)).to be(false)
      end

      it 'lets a Buyer leave but not remove anyone else' do
        own = join(company, company.buyer_role)

        expect(policy.can_remove_member?(own)).to be(true)
        expect(policy.can_remove_member?(other)).to be(false)
      end
    end

    describe '#grantable_roles' do
      it 'lists the roles the caller may give' do
        join(company, company.admin_role)

        expect(policy.grantable_roles(company)).to contain_exactly(company.admin_role, company.buyer_role)
      end
    end

    describe '#company_orders_scope' do
      let!(:own_order) { spree_orders(:placed).tap { |order| order.update!(customer: user, company: company) } }
      let!(:other_order) { spree_orders(:other_placed).tap { |order| order.update!(company: company) } }
      let(:orders) { store.orders.complete.where(company_id: company.id) }

      it "lists everyone's orders with read_company_orders" do
        join(company, company.admin_role)

        expect(policy.company_orders_scope(company, orders)).to contain_exactly(own_order, other_order)
      end

      it 'narrows a Buyer to their own orders' do
        join(company, company.buyer_role)

        expect(policy.company_orders_scope(company, orders)).to contain_exactly(own_order)
      end
    end

    describe '#company_order_documents_scope' do
      let(:order) { spree_orders(:placed).tap { |order| order.update!(company: company) } }
      let!(:shared) { create_document('Specification') }
      let!(:uploaded) { create_document('Tax form', uploaded_by_customer: true) }
      let(:documents) { order.order_documents.customer_visible }

      before { join(company, company.admin_role) }

      def create_document(label, **attributes)
        Spree::OrderDocument.create!(
          order: order, store: store, label: label, customer_visible: true,
          file: { io: StringIO.new("%PDF-1.4\n%%EOF\n"), filename: 'doc.pdf', content_type: 'application/pdf' }, **attributes
        )
      end

      it "keeps a colleague's uploads out" do
        expect(policy.company_order_documents_scope(order, documents)).to contain_exactly(shared)
      end

      it 'gives the buyer their own uploads' do
        order.update!(customer: user)

        expect(policy.company_order_documents_scope(order, documents)).to contain_exactly(shared, uploaded)
      end
    end

    # The override point keeps working: a subclass narrowing standing narrows
    # every key answer with it.
    it 'honours a subclass that narrows company_standing?' do
      join(company, company.admin_role)
      narrowed = Class.new(described_class) do
        def company_standing?(record)
          super && !company_of(record).division?
        end
      end.new(user: user, store: store)

      expect(narrowed.permitted?('write_company_members', on: company)).to be(true)
      expect(narrowed.permitted?('write_company_members', on: division)).to be(false)
    end
  end
end
