require 'spec_helper'
require 'rake'

describe 'spree:taxons:backfill_store_id' do
  subject { Rake::Task[task_name] }

  let(:task_name) { 'spree:taxons:backfill_store_id' }

  before(:all) do
    Rake::Task.define_task(:environment)
    load Spree::Core::Engine.root.join('lib', 'tasks', 'taxons.rake')
  end

  before { subject.reenable }

  let!(:store) do
    Spree::Store.default || Spree::Store.create!(
      name: 'Other Store 1',
      code: 'other-1',
      url: 'other1.example.com',
      mail_from_address: 'no-reply@example.com',
      default_currency: 'USD',
      supported_currencies: 'USD,EUR,GBP',
      default: true
    )
  end

  def taxonomy_with_root
    Spree::Taxonomy.create!(name: 'Shop', store: store).tap do |taxonomy|
      Spree::Category.create!(name: 'Shop', taxonomy: taxonomy, store: store)
      taxonomy.reload
    end
  end

  # ensure_store stamps store_id on create, so null it to reproduce a row
  # created before the column existed. Build the tree first and downgrade
  # afterwards: store_id scopes the nested set, so a child cannot be created
  # under a parent whose store has already been cleared.
  def downgrade!(*categories)
    Spree::Category.unscoped.where(id: categories.map(&:id)).update_all(store_id: nil)
    categories.each(&:reload)
    categories.one? ? categories.first : categories
  end

  context 'taxonomy-backed category' do
    let(:taxonomy) { taxonomy_with_root }
    let!(:category) { downgrade!(Spree::Category.create!(name: 'Category 1', taxonomy: taxonomy)) }


    it 'backfills store_id from the taxonomy' do
      expect { subject.invoke }.to change { category.reload.store_id }.from(nil).to(store.id)
    end
  end

  context 'taxonomy-less taxons in a parent chain' do
    # Root keeps its store (resolved via the taxonomy pass or pre-existing);
    # descendants must inherit it down the chain.
    let!(:root) { Spree::Category.create!(name: 'Root', store: store) }
    let!(:mid) { Spree::Category.create!(name: 'Mid', parent: root) }
    let!(:leaf) { Spree::Category.create!(name: 'Leaf', parent: mid) }

    # Downgrade only once the chain exists, so each child is built under a
    # parent that still has its store.
    before { downgrade!(mid, leaf) }

    it 'resolves every level from the nearest resolved ancestor' do
      subject.invoke

      expect(mid.reload.store_id).to eq(store.id)
      expect(leaf.reload.store_id).to eq(store.id)
    end

    it 'is idempotent — a re-run changes nothing' do
      subject.invoke
      subject.reenable
      expect { subject.invoke }.not_to change { [mid.reload.store_id, leaf.reload.store_id] }
    end
  end

  context 'when nothing needs backfilling' do
    # Every category already has a store_id — the task must still run cleanly.
    # The buggy join-update raised at SQL-parse time even with zero matching rows.
    let!(:category) { Spree::Category.create!(name: 'Category 2', taxonomy: taxonomy_with_root) }

    it 'is a safe no-op' do
      expect { subject.invoke }.not_to raise_error
    end
  end

  context 'taxonomy-less root with no resolvable ancestor' do
    # No taxonomy and no parent to inherit from — the backfill has no store to
    # resolve it against, so the row is intentionally left untouched rather than
    # defaulted (ensure_store's current-store fallback needs request context the
    # task doesn't have).
    let!(:orphan) { downgrade!(Spree::Category.create!(name: 'Orphan', store: store)) }

    it 'leaves store_id nil' do
      expect { subject.invoke }.not_to change { orphan.reload.store_id }.from(nil)
    end
  end
end
