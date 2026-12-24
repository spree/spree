require 'spec_helper'

describe Spree::Company, type: :model do
  use_record_fixtures

  let(:new_record) { Spree::Company.new(name: 'Acme') }

  it_behaves_like 'metadata'

  let(:store) { @default_store }

  describe 'store binding' do
    it 'refuses to move between stores once saved' do
      company = Spree::Company.create!(name: 'Acme Corp 1', store: store)

      company.store = spree_stores(:other)

      expect(company).not_to be_valid
    end

    it 'is reachable through the store' do
      company = Spree::Company.create!(name: 'Acme Corp 2', store: store)

      expect(store.companies).to include(company)
      expect(Spree::Company.for_store(store)).to include(company)
    end
  end

  # The former external_id column moved to Spree::ExternalReference so a company
  # can be known to an ERP and a CRM at once (docs/plans/6.0-third-party-pricing-inventory.md).
  describe 'external references' do
    it 'is unique per store and system' do
      Spree::Company.create!(name: 'Acme Corp 3', store: store).set_external_id('erp', 'ACME')
      duplicate = Spree::Company.create!(name: 'Acme Corp 4', store: store)

      expect { duplicate.set_external_id('erp', 'ACME') }.to raise_error(ActiveRecord::RecordInvalid)
    end

    it 'allows the same reference in another store' do
      Spree::Company.create!(name: 'Acme Corp 5', store: store).set_external_id('erp', 'ACME')
      elsewhere = Spree::Company.create!(name: 'Acme Corp 6', store: spree_stores(:other))

      expect(elsewhere.set_external_id('erp', 'ACME')).to be_persisted
    end

    it 'lets several companies carry no reference' do
      Spree::Company.create!(name: 'Acme Corp 7', store: store)

      expect(Spree::Company.new(name: 'Acme Corp 8', store: store)).to be_valid
    end
  end

  describe 'the tree' do
    let(:root) { Spree::Company.create!(name: 'Acme Corp 9', store: store) }

    it 'refuses a division at the root' do
      expect(Spree::Company.new(name: 'Acme Corp 10', store: store, kind: 'division')).not_to be_valid
    end

    it 'accepts a division under a company' do
      expect(Spree::Company.new(name: 'Acme Corp 11', store: store, kind: 'division', parent: root)).to be_valid
    end

    it 'refuses a parent from another store' do
      foreign = Spree::Company.create!(name: 'Acme Corp 12', store: spree_stores(:other))

      expect(Spree::Company.new(name: 'Acme Corp 13', store: store, parent: foreign)).not_to be_valid
    end

    it 'refuses a cycle' do
      child = Spree::Company.create!(name: 'Acme Corp 14', store: store, parent: root)
      root.parent = child

      expect(root).not_to be_valid
      expect(root.errors[:parent]).to be_present
    end

    it 'refuses to become its own parent' do
      root.parent = root

      expect(root).not_to be_valid
    end

    it 'caps the depth' do
      node = root
      (Spree::Company::MAX_DEPTH - 1).times do
        node = Spree::Company.create!(name: "Acme Corp #{SecureRandom.hex(3)}", store: store, parent: node)
      end

      expect(Spree::Company.new(name: 'Acme Corp 16', store: store, parent: node)).not_to be_valid
    end

    it 'refuses re-parenting that pushes the subtree past the cap' do
      deep = root
      (Spree::Company::MAX_DEPTH - 2).times do
        deep = Spree::Company.create!(name: "Acme Corp #{SecureRandom.hex(3)}", store: store, parent: deep)
      end
      branch = Spree::Company.create!(name: 'Acme Corp 18', store: store)
      Spree::Company.create!(
        name: 'Acme Corp 20',
        store: store,
        parent: Spree::Company.create!(name: 'Acme Corp 20', store: store, parent: branch)
      )

      branch.parent = deep

      expect(branch).not_to be_valid
      expect(branch.errors[:parent]).to be_present
    end

    it 'walks ancestors leaf to root' do
      child = Spree::Company.create!(name: 'Acme Corp 21', store: store, parent: root)
      grandchild = Spree::Company.create!(name: 'Acme Corp 22', store: store, parent: child)

      expect(grandchild.ancestors).to eq([child, root])
      expect(grandchild.self_and_ancestors).to eq([grandchild, child, root])
      expect(grandchild.root).to eq(root)
    end

    it 'collects the subtree' do
      child = Spree::Company.create!(name: 'Acme Corp 23', store: store, parent: root)
      grandchild = Spree::Company.create!(name: 'Acme Corp 24', store: store, parent: child)
      Spree::Company.create!(name: 'Acme Corp 25', store: store) # unrelated

      expect(root.self_and_descendants).to contain_exactly(root, child, grandchild)
      expect(root.descendants).to contain_exactly(child, grandchild)
    end

    it 'destroys the subtree with the node' do
      child = Spree::Company.create!(name: 'Acme Corp 26', store: store, parent: root)
      Spree::Company.create!(name: 'Acme Corp 27', store: store, parent: child)

      expect { root.destroy }.to change(Spree::Company, :count).by(-3)
    end
  end

  describe '#members_count' do
    let(:root) { Spree::Company.create!(name: 'Acme Corp 28', store: store) }

    it 'counts the members of the node and of every unit below it' do
      child = Spree::Company.create!(name: 'Acme Corp 29', store: store, parent: root, kind: 'division')
      grandchild = Spree::Company.create!(name: 'Acme Corp 30', store: store, parent: child, kind: 'division')
      Spree::CompanyMembership.create!(customer: spree_customers(:jane), company: root)
      Spree::CompanyMembership.create!(customer: spree_customers(:sam), company: child)
      Spree::CompanyMembership.create!(customer: spree_customers(:ana), company: grandchild)
      Spree::CompanyMembership.create!(
        customer: spree_customers(:lee),
        company: Spree::Company.create!(name: 'Acme Corp 31', store: store)
      ) # unrelated tree

      expect(root.members_count).to eq(3)
      expect(child.members_count).to eq(2)
      expect(grandchild.members_count).to eq(1)
    end

    it 'counts a member of two units in the same subtree once' do
      child = Spree::Company.create!(name: 'Acme Corp 32', store: store, parent: root, kind: 'division')
      customer = spree_customers(:jane)
      Spree::CompanyMembership.create!(company: root, customer: customer)
      Spree::CompanyMembership.create!(company: child, customer: customer)

      expect(root.members_count).to eq(1)
    end
  end

  describe '#legal_entity' do
    let(:root) { Spree::Company.create!(name: 'Acme Corp 33', store: store) }

    it 'is the node itself for a company' do
      expect(root.legal_entity).to eq(root)
    end

    it 'is the nearest self-or-ancestor company for a division' do
      division = Spree::Company.create!(name: 'Acme Corp 34', store: store, kind: 'division', parent: root)
      nested = Spree::Company.create!(name: 'Acme Corp 35', store: store, kind: 'division', parent: division)

      expect(nested.legal_entity).to eq(root)
    end

    # A subsidiary never borrows its parent's registration: the walk stops at
    # the first company node whether or not it holds anything.
    it 'stops at the nearest company node' do
      subsidiary = Spree::Company.create!(name: 'Acme Corp 36', store: store, parent: root)
      division = Spree::Company.create!(name: 'Acme Corp 37', store: store, kind: 'division', parent: subsidiary)

      expect(division.legal_entity).to eq(subsidiary)
    end
  end

  describe 'kind changes' do
    it 'refuses turning a registration-holding company into a division' do
      root = Spree::Company.create!(name: 'Acme Corp 38', store: store)
      child = Spree::Company.create!(name: 'Acme Corp 39', store: store, parent: root)
      Spree::TaxIdentifier.create!(kind: 'eu_vat', value: 'DE100000016', owner: child)

      child.kind = 'division'

      expect(child).not_to be_valid
      expect(child.errors[:kind]).to be_present
    end

    # Even without registrations of its own, a company node anchors the
    # divisions below it — demoting it would silently re-resolve their
    # legal_entity to a higher ancestor.
    it 'refuses demoting a company that anchors division children' do
      root = Spree::Company.create!(name: 'Acme Corp 40', store: store)
      child = Spree::Company.create!(name: 'Acme Corp 41', store: store, parent: root)
      Spree::Company.create!(name: 'Acme Corp 42', store: store, kind: 'division', parent: child)

      child.kind = 'division'

      expect(child).not_to be_valid
      expect(child.errors[:kind]).to be_present
    end

    it 'allows demoting a company whose children are all companies' do
      root = Spree::Company.create!(name: 'Acme Corp 43', store: store)
      child = Spree::Company.create!(name: 'Acme Corp 44', store: store, parent: root)
      Spree::Company.create!(name: 'Acme Corp 45', store: store, parent: child)

      child.kind = 'division'

      expect(child).to be_valid
    end
  end

  describe 'default addresses' do
    let(:root) { Spree::Company.create!(name: 'Acme Corp 46', store: store) }
    let(:division) { Spree::Company.create!(name: 'Acme Corp 47', store: store, kind: 'division', parent: root) }

    it 'reads its own default first' do
      own = Spree::Address.create!(
        address1: '1 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        label: 'Site 1',
        owner: division
      )
      division.update!(default_bill_address: own)

      expect(division.default_billing_address).to eq(own)
    end

    it 'falls back to the nearest ancestor default' do
      inherited = Spree::Address.create!(
        address1: '2 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        label: 'Site 2',
        owner: root
      )
      root.update!(default_ship_address: inherited)

      expect(division.default_shipping_address).to eq(inherited)
    end

    # The address answers this for whichever owner holds it, so a company's
    # entry reports its own node's choice rather than always false.
    it 'reports the default on the address itself' do
      own = Spree::Address.create!(
        address1: '3 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        label: 'Site 3',
        owner: division
      )
      division.update!(default_bill_address: own)

      expect(own.reload.is_default_billing?).to be(true)
      expect(own.is_default_shipping?).to be(false)
    end

    it 'is nil when nobody set one' do
      expect(division.default_billing_address).to be_nil
    end
  end

  describe 'deletion' do
    # There is no foreign key behind spree_orders.company_id and children are
    # destroyed with the node, so an unguarded delete would strand a placed
    # order — losing the anchor that explains how it was taxed.
    it 'refuses while an order was placed for the node' do
      company = Spree::Company.create!(name: 'Acme Corp 48', store: store)
      order = spree_orders(:placed)
      order.update_columns(company_id: company.id)

      expect(company.destroy).to be(false)
      expect(company.errors[:base]).to be_present
      expect(Spree::Company.where(id: company.id)).to exist
    end

    it 'refuses while a division below it has orders' do
      root = Spree::Company.create!(name: 'Acme Corp 49', store: store)
      division = Spree::Company.create!(name: 'Acme Corp 50', store: store, kind: 'division', parent: root)
      order = spree_orders(:placed)
      order.update_columns(company_id: division.id)

      expect(root.destroy).to be(false)
      expect(Spree::Company.where(id: division.id)).to exist
    end

    # An in-flight basket is not a record anyone has to explain later.
    it 'allows deletion with only carts attached' do
      company = Spree::Company.create!(name: 'Acme Corp 51', store: store)
      spree_carts(:empty).update_columns(company_id: company.id)

      expect(company.destroy).to be_truthy
    end
  end

  describe 'member roles' do
    let(:company) { Spree::Company.create!(name: 'Acme Corp 52') }
    let(:division) { Spree::Company.create!(name: 'Division 1', kind: 'division', parent: company) }
    let(:customer) do
      Spree.customer_class.create!(
        email: 'customer1@example.com',
        password: 'secret123',
        first_name: 'Jane',
        last_name: 'Doe',
        store: company.store
      )
    end

    describe '#permission_keys_for' do
      it 'is empty without standing' do
        expect(company.permission_keys_for(customer)).to be_empty
        expect(company.permission_keys_for(nil)).to be_empty
      end

      it 'reaches down the tree' do
        Spree::CompanyMembership.create!(company: company, customer: customer, role: company.admin_role)

        expect(division.permission_keys_for(customer)).to include('write_company_members')
      end

      # The widest wins: adding someone to a division never takes power away.
      it 'unions memberships on the node and above' do
        Spree::CompanyMembership.create!(company: company, customer: customer, role: company.admin_role)
        Spree::CompanyMembership.create!(company: division, customer: customer)

        expect(division.permission_keys_for(customer)).to include('write_company_members', 'write_company_carts')
      end

      it 'does not reach up the tree' do
        Spree::CompanyMembership.create!(company: division, customer: customer, role: division.admin_role)

        expect(company.permission_keys_for(customer)).to be_empty
      end

      it 'keeps members their roles when the company moves' do
        membership = Spree::CompanyMembership.create!(company: division, customer: customer, role: division.admin_role)
        division.update!(parent: Spree::Company.create!(name: 'Acme Corp 53', store: company.store))

        expect(membership.reload.role).to eq(division.admin_role)
        expect(division.permission_keys_for(customer)).to include('write_company_members')
      end
    end

    describe 'moving a division' do
      it 'locks the division and both parent chains before saving' do
        root = Spree::Company.create!(name: 'Acme Corp 54')
        other = Spree::Company.create!(name: 'Acme Corp 55', store: root.store)
        division = Spree::Company.create!(name: 'Acme Corp 56', store: root.store, kind: 'division', parent: root)
        locked = []
        allow(Spree::Company).to receive(:where).and_wrap_original do |original, *args, **kwargs|
          relation = original.call(*args, **kwargs)
          allow(relation).to receive(:lock).and_wrap_original do |lock|
            locked.concat(kwargs[:id])
            lock.call
          end
          relation
        end

        division.update!(parent: other)

        expect(locked).to contain_exactly(root.id, other.id, division.id)
      end

      # The other move is written with the query cache left as it was, as it
      # would be by another process.
      it 'is refused when another move changed a root before the lock was held' do
        root = Spree::Company.create!(name: 'Acme Corp 57')
        other = Spree::Company.create!(name: 'Acme Corp 58', store: root.store)
        new_root = Spree::Company.create!(name: 'Acme Corp 59', store: root.store)
        division = Spree::Company.create!(name: 'Acme Corp 60', store: root.store, kind: 'division', parent: root)
        allow(division).to receive(:moved_tree_parents).and_wrap_original do |original|
          original.call.tap do
            Spree::Company.uncached(dirties: false) do
              Spree::Company.where(id: other.id).update_all(parent_id: new_root.id)
            end
          end
        end

        ActiveRecord::Base.cache do
          expect(division.update(parent: other)).to be(false)
        end
        expect(division.errors[:parent]).to be_present
        expect(division.reload.parent).to eq(root)
      end
    end

    describe '.sole_standing_for' do
      it 'counts buying inherited from a parent, so two eligible nodes resolve to none' do
        division = Spree::Company.create!(name: 'Acme Corp 61', store: company.store, kind: 'division', parent: company)
        division_viewer = division.roles.create!(name: 'viewer', permissions: %w[read_company_profile])
        Spree::CompanyMembership.create!(company: company, customer: customer)
        Spree::CompanyMembership.create!(company: division, customer: customer, role: division_viewer)

        expect(Spree::Company.sole_standing_for(store: company.store, customer: customer)).to be_nil
      end
    end

    describe '#locked_permission_keys_for' do
      it "reads the customer's keys, inherited ones included, with their roles locked" do
        division = Spree::Company.create!(name: 'Acme Corp 62', store: company.store, kind: 'division', parent: company)
        Spree::CompanyMembership.create!(company: company, customer: customer, role: company.buyer_role)
        Spree::CompanyMembership.create!(customer: spree_customers(:jane), company: division, role: division.admin_role)
        role_scope = nil
        allow(ActiveRecord::Associations::Preloader).to receive(:new).and_wrap_original do |build, **options|
          role_scope = options[:scope] if options[:associations] == :role
          build.call(**options)
        end

        expect(division.locked_permission_keys_for(customer.id)).to match_array(company.buyer_role.granted_keys)
        expect(role_scope.lock_value).to be_truthy
      end
    end

    describe '#keeps_member_manager?' do
      let!(:manager) { Spree::CompanyMembership.create!(company: company, customer: customer, role: company.admin_role) }

      it 'refuses removing or demoting the last manager' do
        expect(company.keeps_member_manager?(manager)).to be(false)
        expect(company.keeps_member_manager?(manager, role: company.buyer_role)).to be(false)
        expect(company.keeps_member_manager?(manager, role: company.admin_role)).to be(true)
      end

      it 'allows it when another manager remains, here or above' do
        Spree::CompanyMembership.create!(customer: spree_customers(:jane), company: company, role: company.admin_role)

        expect(company.keeps_member_manager?(manager)).to be(true)
      end

      it 'counts a manager of a company above' do
        division_manager = Spree::CompanyMembership.create!(
          company: division,
          customer: Spree.customer_class.create!(email: 'customer2@example.com', password: 'secret123', first_name: 'Jane', last_name: 'Doe',
                                                 store: company.store),
          role: division.admin_role
        )

        expect(division.keeps_member_manager?(division_manager)).to be(true)
      end

      it 'always lets a Buyer go' do
        buyer = Spree::CompanyMembership.create!(customer: spree_customers(:jane), company: company)

        expect(company.keeps_member_manager?(buyer)).to be(true)
      end
    end

    it 'is destroyed with its members, invitations and roles' do
      Spree::CompanyMembership.create!(customer: spree_customers(:jane), company: company, role: company.admin_role)
      Spree::CompanyInvitation.create!(email: 'colleague1@example.com', company: company)

      expect { company.destroy! }.to change(Spree::CompanyRole, :count).by(-2)
      expect(Spree::CompanyMembership.where(company_id: company.id)).to be_empty
    end
  end
end
