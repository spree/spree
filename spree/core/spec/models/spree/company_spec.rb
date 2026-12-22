require 'spec_helper'

describe Spree::Company, type: :model do
  it_behaves_like 'metadata'

  let(:store) { @default_store }

  describe 'store binding' do
    it 'refuses to move between stores once saved' do
      company = create(:company, store: store)

      company.store = create(:store)

      expect(company).not_to be_valid
    end

    it 'is reachable through the store' do
      company = create(:company, store: store)

      expect(store.companies).to include(company)
      expect(Spree::Company.for_store(store)).to include(company)
    end
  end

  # The former external_id column moved to Spree::ExternalReference so a company
  # can be known to an ERP and a CRM at once (docs/plans/6.0-third-party-pricing-inventory.md).
  describe 'external references' do
    it 'is unique per store and system' do
      create(:company, store: store).set_external_id('erp', 'ACME')
      duplicate = create(:company, store: store)

      expect { duplicate.set_external_id('erp', 'ACME') }.to raise_error(ActiveRecord::RecordInvalid)
    end

    it 'allows the same reference in another store' do
      create(:company, store: store).set_external_id('erp', 'ACME')
      elsewhere = create(:company, store: create(:store))

      expect(elsewhere.set_external_id('erp', 'ACME')).to be_persisted
    end

    it 'lets several companies carry no reference' do
      create(:company, store: store)

      expect(build(:company, store: store)).to be_valid
    end
  end

  describe 'the tree' do
    let(:root) { create(:company, store: store) }

    it 'refuses a division at the root' do
      expect(build(:company, store: store, kind: 'division')).not_to be_valid
    end

    it 'accepts a division under a company' do
      expect(build(:company, store: store, kind: 'division', parent: root)).to be_valid
    end

    it 'refuses a parent from another store' do
      foreign = create(:company, store: create(:store))

      expect(build(:company, store: store, parent: foreign)).not_to be_valid
    end

    it 'refuses a cycle' do
      child = create(:company, store: store, parent: root)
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
        node = create(:company, store: store, parent: node)
      end

      expect(build(:company, store: store, parent: node)).not_to be_valid
    end

    it 'refuses re-parenting that pushes the subtree past the cap' do
      deep = root
      (Spree::Company::MAX_DEPTH - 2).times do
        deep = create(:company, store: store, parent: deep)
      end
      branch = create(:company, store: store)
      create(:company, store: store, parent: create(:company, store: store, parent: branch))

      branch.parent = deep

      expect(branch).not_to be_valid
      expect(branch.errors[:parent]).to be_present
    end

    it 'walks ancestors leaf to root' do
      child = create(:company, store: store, parent: root)
      grandchild = create(:company, store: store, parent: child)

      expect(grandchild.ancestors).to eq([child, root])
      expect(grandchild.self_and_ancestors).to eq([grandchild, child, root])
      expect(grandchild.root).to eq(root)
    end

    it 'collects the subtree' do
      child = create(:company, store: store, parent: root)
      grandchild = create(:company, store: store, parent: child)
      create(:company, store: store) # unrelated

      expect(root.self_and_descendants).to contain_exactly(root, child, grandchild)
      expect(root.descendants).to contain_exactly(child, grandchild)
    end

    it 'destroys the subtree with the node' do
      child = create(:company, store: store, parent: root)
      create(:company, store: store, parent: child)

      expect { root.destroy }.to change(Spree::Company, :count).by(-3)
    end
  end

  describe '#members_count' do
    let(:root) { create(:company, store: store) }

    it 'counts the members of the node and of every unit below it' do
      child = create(:company, store: store, parent: root, kind: 'division')
      grandchild = create(:company, store: store, parent: child, kind: 'division')
      create(:company_membership, company: root)
      create(:company_membership, company: child)
      create(:company_membership, company: grandchild)
      create(:company_membership, company: create(:company, store: store)) # unrelated tree

      expect(root.members_count).to eq(3)
      expect(child.members_count).to eq(2)
      expect(grandchild.members_count).to eq(1)
    end

    it 'counts a member of two units in the same subtree once' do
      child = create(:company, store: store, parent: root, kind: 'division')
      customer = create(:customer)
      create(:company_membership, company: root, customer: customer)
      create(:company_membership, company: child, customer: customer)

      expect(root.members_count).to eq(1)
    end
  end

  describe '#legal_entity' do
    let(:root) { create(:company, store: store) }

    it 'is the node itself for a company' do
      expect(root.legal_entity).to eq(root)
    end

    it 'is the nearest self-or-ancestor company for a division' do
      division = create(:company, store: store, kind: 'division', parent: root)
      nested = create(:company, store: store, kind: 'division', parent: division)

      expect(nested.legal_entity).to eq(root)
    end

    # A subsidiary never borrows its parent's registration: the walk stops at
    # the first company node whether or not it holds anything.
    it 'stops at the nearest company node' do
      subsidiary = create(:company, store: store, parent: root)
      division = create(:company, store: store, kind: 'division', parent: subsidiary)

      expect(division.legal_entity).to eq(subsidiary)
    end
  end

  describe 'kind changes' do
    it 'refuses turning a registration-holding company into a division' do
      root = create(:company, store: store)
      child = create(:company, store: store, parent: root)
      create(:tax_identifier, owner: child)

      child.kind = 'division'

      expect(child).not_to be_valid
      expect(child.errors[:kind]).to be_present
    end

    # Even without registrations of its own, a company node anchors the
    # divisions below it — demoting it would silently re-resolve their
    # legal_entity to a higher ancestor.
    it 'refuses demoting a company that anchors division children' do
      root = create(:company, store: store)
      child = create(:company, store: store, parent: root)
      create(:company, store: store, kind: 'division', parent: child)

      child.kind = 'division'

      expect(child).not_to be_valid
      expect(child.errors[:kind]).to be_present
    end

    it 'allows demoting a company whose children are all companies' do
      root = create(:company, store: store)
      child = create(:company, store: store, parent: root)
      create(:company, store: store, parent: child)

      child.kind = 'division'

      expect(child).to be_valid
    end
  end

  describe 'default addresses' do
    let(:root) { create(:company, store: store) }
    let(:division) { create(:company, store: store, kind: 'division', parent: root) }

    it 'reads its own default first' do
      own = create(:company_address, owner: division)
      division.update!(default_bill_address: own)

      expect(division.default_billing_address).to eq(own)
    end

    it 'falls back to the nearest ancestor default' do
      inherited = create(:company_address, owner: root)
      root.update!(default_ship_address: inherited)

      expect(division.default_shipping_address).to eq(inherited)
    end

    # The address answers this for whichever owner holds it, so a company's
    # entry reports its own node's choice rather than always false.
    it 'reports the default on the address itself' do
      own = create(:company_address, owner: division)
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
      company = create(:company, store: store)
      order = create(:completed_order_with_totals, store: store)
      order.update_columns(company_id: company.id)

      expect(company.destroy).to be(false)
      expect(company.errors[:base]).to be_present
      expect(Spree::Company.where(id: company.id)).to exist
    end

    it 'refuses while a division below it has orders' do
      root = create(:company, store: store)
      division = create(:company, store: store, kind: 'division', parent: root)
      order = create(:completed_order_with_totals, store: store)
      order.update_columns(company_id: division.id)

      expect(root.destroy).to be(false)
      expect(Spree::Company.where(id: division.id)).to exist
    end

    # An in-flight basket is not a record anyone has to explain later.
    it 'allows deletion with only carts attached' do
      company = create(:company, store: store)
      create(:cart, store: store).update_columns(company_id: company.id)

      expect(company.destroy).to be_truthy
    end
  end

  describe 'member roles' do
    let(:company) { create(:company) }
    let(:division) { create(:company_division, parent: company) }
    let(:customer) { create(:customer, store: company.store) }

    describe '#permission_keys_for' do
      it 'is empty without standing' do
        expect(company.permission_keys_for(customer)).to be_empty
        expect(company.permission_keys_for(nil)).to be_empty
      end

      it 'reaches down the tree' do
        create(:company_membership, company: company, customer: customer, role: company.admin_role)

        expect(division.permission_keys_for(customer)).to include('write_company_members')
      end

      # The widest wins: adding someone to a division never takes power away.
      it 'unions memberships on the node and above' do
        create(:company_membership, company: company, customer: customer, role: company.admin_role)
        create(:company_membership, company: division, customer: customer)

        expect(division.permission_keys_for(customer)).to include('write_company_members', 'write_company_carts')
      end

      it 'does not reach up the tree' do
        create(:company_membership, company: division, customer: customer, role: division.admin_role)

        expect(company.permission_keys_for(customer)).to be_empty
      end

      it 'keeps members their roles when the company moves' do
        membership = create(:company_membership, company: division, customer: customer, role: division.admin_role)
        division.update!(parent: create(:company, store: company.store))

        expect(membership.reload.role).to eq(division.admin_role)
        expect(division.permission_keys_for(customer)).to include('write_company_members')
      end
    end

    describe 'moving a division' do
      it 'locks the division and both parent chains before saving' do
        root = create(:company)
        other = create(:company, store: root.store)
        division = create(:company, store: root.store, kind: 'division', parent: root)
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
        root = create(:company)
        other = create(:company, store: root.store)
        new_root = create(:company, store: root.store)
        division = create(:company, store: root.store, kind: 'division', parent: root)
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
        division = create(:company, store: company.store, kind: 'division', parent: company)
        division_viewer = division.roles.create!(name: 'viewer', permissions: %w[read_company_profile])
        create(:company_membership, company: company, customer: customer)
        create(:company_membership, company: division, customer: customer, role: division_viewer)

        expect(Spree::Company.sole_standing_for(store: company.store, customer: customer)).to be_nil
      end
    end

    describe '#locked_permission_keys_for' do
      it "reads the customer's keys, inherited ones included, with their roles locked" do
        division = create(:company, store: company.store, kind: 'division', parent: company)
        create(:company_membership, company: company, customer: customer, role: company.buyer_role)
        create(:company_membership, company: division, role: division.admin_role)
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
      let!(:manager) { create(:company_membership, company: company, customer: customer, role: company.admin_role) }

      it 'refuses removing or demoting the last manager' do
        expect(company.keeps_member_manager?(manager)).to be(false)
        expect(company.keeps_member_manager?(manager, role: company.buyer_role)).to be(false)
        expect(company.keeps_member_manager?(manager, role: company.admin_role)).to be(true)
      end

      it 'allows it when another manager remains, here or above' do
        create(:company_membership, company: company, role: company.admin_role)

        expect(company.keeps_member_manager?(manager)).to be(true)
      end

      it 'counts a manager of a company above' do
        division_manager = create(:company_membership, company: division, customer: create(:customer, store: company.store),
                                                       role: division.admin_role)

        expect(division.keeps_member_manager?(division_manager)).to be(true)
      end

      it 'always lets a Buyer go' do
        buyer = create(:company_membership, company: company)

        expect(company.keeps_member_manager?(buyer)).to be(true)
      end
    end

    it 'is destroyed with its members, invitations and roles' do
      create(:company_membership, company: company, role: company.admin_role)
      create(:company_invitation, company: company)

      expect { company.destroy! }.to change(Spree::CompanyRole, :count).by(-2)
      expect(Spree::CompanyMembership.where(company_id: company.id)).to be_empty
    end
  end
end
