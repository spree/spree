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

    # Deleting the entry a node defaults to behaves like a customer's address
    # book: the most recent remaining entry takes its place, or the slot clears.
    describe 'when the default entry is deleted' do
      let!(:older) { create(:company_address, owner: division, label: 'Older') }
      let!(:newer) { create(:company_address, owner: division, label: 'Newer') }
      let!(:default) { create(:company_address, owner: division, label: 'Default') }

      before { division.update!(default_bill_address: default, default_ship_address: default) }

      it 'moves both slots to the most recent remaining entry' do
        default.destroy

        expect(division.reload.default_bill_address_id).to eq(newer.id)
        expect(division.default_ship_address_id).to eq(newer.id)
      end

      it 'clears both slots when no entry remains' do
        [older, newer].each(&:destroy)
        default.destroy

        expect(division.reload.default_bill_address_id).to be_nil
        expect(division.default_ship_address_id).to be_nil
      end

      it 'skips a soft-deleted entry' do
        newer.update_columns(deleted_at: Time.current)
        default.destroy

        expect(division.reload.default_bill_address_id).to eq(older.id)
      end

      it 'moves only the slot the entry held' do
        division.update!(default_ship_address: older)
        default.destroy

        expect(division.reload.default_bill_address_id).to eq(newer.id)
        expect(division.default_ship_address_id).to eq(older.id)
      end

      it 'does the same when the entry is only archived because an order used it' do
        create(:completed_order_with_totals, bill_address: default, ship_address: default)
        default.destroy

        expect(default.reload.deleted_at).to be_present
        expect(division.reload.default_bill_address_id).to eq(newer.id)
        expect(division.default_ship_address_id).to eq(newer.id)
      end

      it 'leaves the ancestor default alone' do
        inherited = create(:company_address, owner: root)
        root.update!(default_bill_address: inherited)
        default.destroy

        expect(root.reload.default_bill_address_id).to eq(inherited.id)
      end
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

    it 'deletes a node together with the entry it defaults to' do
      company = create(:company, store: store)
      entry = create(:company_address, owner: company)
      company.update!(default_bill_address: entry, default_ship_address: entry)

      expect(company.destroy).to be_truthy
      expect(Spree::Address.where(id: entry.id)).not_to exist
    end
  end
end
