require 'spec_helper'
require 'rake'

describe 'spree:migrate_taxons_to_categories_and_collections' do
  use_record_fixtures

  include_context 'with legacy Action Text'

  subject { Rake::Task[task_name] }

  let(:task_name) { 'spree:migrate_taxons_to_categories_and_collections' }

  before(:all) do
    Rake::Task.define_task(:environment)
    load Spree::Core::Engine.root.join('lib', 'tasks', 'categories_and_collections.rake')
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

  def taxonomy_with_root(name = 'Shop')
    Spree::Taxonomy.create!(name: name, store: store).tap do |taxonomy|
      Spree::Category.create!(name: name, taxonomy: taxonomy, store: store)
      taxonomy.reload
    end
  end

  describe 'automatic categories -> collections' do
    let(:taxonomy) { taxonomy_with_root }
    let!(:category) do
      Spree::Category.create!(
        taxonomy: taxonomy,
        store: store,
        name: 'On Sale',
        automatic: true,
        sort_order: 'price asc',
        rules_match_policy: 'all'
      )
    end
    let!(:rule) { Spree::TaxonRules::Tag.create!(taxon: category, value: 'sale', match_policy: 'is_equal_to') }
    let!(:product) do
      Spree::Product.create!(
        name: 'Product 1',
        sku: 'PRODUCT-1',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        store: store
      )
    end
    let!(:membership) { Spree::ProductCategory.create!(category: category, product: product, position: 1) }

    it 'creates a Collection mirroring the category and deletes the category' do
      permalink = category[:permalink]

      subject.invoke

      collection = Spree::Collection.find_by(store: store, permalink: permalink)
      expect(collection).to be_present
      expect(collection).to be_automatic
      expect(collection.name).to eq('On Sale')
      expect(collection.rules_match_policy).to eq('all')
      expect(collection.sort_order).to eq('price asc')

      expect(collection.rules.map(&:type)).to eq(['Spree::CollectionRules::Tag'])
      expect(collection.rules.first).to have_attributes(value: 'sale', match_policy: 'is_equal_to')

      expect(collection.products).to contain_exactly(product)
      expect(collection.reload.products_count).to eq(1)
      expect(product.reload.collections_count).to eq(1)

      expect(Spree::Category.unscoped.exists?(category.id)).to be(false)
    end
  end

  describe 'manual categories' do
    let(:taxonomy) { taxonomy_with_root }
    # A child of the root, so the root survives the childless-root sweep.
    let!(:category) { Spree::Category.create!(name: 'Category 2', taxonomy: taxonomy, store: store, parent: taxonomy.root) }

    it 'keeps them as store-owned categories, severs taxonomy_id, creates no collection' do
      root = taxonomy.root

      subject.invoke

      expect(Spree::Category.unscoped.exists?(category.id)).to be(true)
      expect(category.reload.taxonomy_id).to be_nil
      # the root has a child, so it stays — as a top-level store-owned category
      expect(Spree::Category.unscoped.exists?(root.id)).to be(true)
      expect(root.reload.taxonomy_id).to be_nil
      expect(Spree::Collection.where(store: store)).to be_empty
    end
  end

  describe 'taxonomy roots left childless' do
    let!(:taxonomy) { taxonomy_with_root }

    it 'drops a taxonomy root with no children' do
      root = taxonomy.root

      subject.invoke

      expect(Spree::Category.unscoped.exists?(root.id)).to be(false)
    end
  end

  describe 'backfilling renamed class-name strings' do
    let!(:custom_field) do
      Spree::CustomField.create!(
        resource: spree_products(:shirt),
        custom_field_definition: Spree::CustomFieldDefinition.create!(namespace: 'custom', key: 'custom_field_1', label: 'Custom Field',
                                                                      field_type: 'Spree::CustomFields::ShortText', resource_type: 'Spree::Product',
                                                                      storefront_visible: true),
        value: 'test_value',
        type: 'Spree::CustomFields::ShortText'
      ).tap { |m| m.update_column(:resource_type, 'Spree::Taxon') }
    end
    let!(:promotion_rule) do
      Spree::Promotion::Rules::Category.create!(
        promotion: Spree::Promotion.create!(name: 'Promo', code: 'CODE-1', starts_at: 1.hour.ago)
      ).tap { |r| r.update_column(:type, 'Spree::Promotion::Rules::Taxon') }
    end

    it 'rewrites Spree::Taxon* strings to Spree::Category*' do
      subject.invoke

      expect(custom_field.reload.resource_type).to eq('Spree::Category')
      expect(Spree::PromotionRule.where(id: promotion_rule.id).pick(:type)).to eq('Spree::Promotion::Rules::Category')
    end
  end

  describe 'ActionText descriptions on surviving categories' do
    let(:taxonomy) { taxonomy_with_root }
    let!(:category) do
      Spree::Category.create!(name: 'Category 3', taxonomy: taxonomy, store: store, parent: taxonomy.root).tap do |c|
        # A pre-6.0 install holds the description in an Action Text row typed as
        # Spree::Taxon. Categories store description in their own column now, so
        # the legacy row is written directly rather than through the model.
        ActionText::RichText.create!(
          name: 'description', body: '<div>Kept description</div>',
          record_type: 'Spree::Taxon', record_id: c.id
        )
      end
    end

    # The rows themselves are copied into the description column later, by
    # spree:migrate_rich_text_to_columns — this task only has to retype them so
    # that copy can still find them after the rename.
    it 'backfills record_type so the rich-text description survives the rename' do
      subject.invoke

      row = ActionText::RichText.find_by(record_id: category.id, name: 'description')
      expect(row.record_type).to eq('Spree::Category')
      expect(row.body.to_plain_text).to eq('Kept description')
    end
  end

  describe 'idempotency' do
    let(:taxonomy) { taxonomy_with_root }
    let!(:category) { Spree::Category.create!(taxonomy: taxonomy, store: store, name: 'On Sale', automatic: true) }
    let!(:rule) { Spree::TaxonRules::Tag.create!(taxon: category, value: 'sale', match_policy: 'is_equal_to') }

    it 'is safe to run twice without duplicating collections' do
      subject.invoke
      subject.reenable

      expect { subject.invoke }.not_to raise_error
      expect(Spree::Collection.where(store: store).count).to eq(1)
    end
  end

  # Pre-6.0 permalinks were unique per taxonomy, so one store could hold two
  # identical permalinks under different taxonomies. In 6.0 the permalink is the
  # category's full path and must be unique per store — without disambiguation the
  # backfill trips the unique index and aborts the task, leaving a half-migrated store.
  describe 'colliding permalinks' do
    # Builds +count+ taxonomies whose roots share a permalink, each keeping a child
    # so the childless-root sweep can't quietly resolve the collision for us.
    def build_colliding_roots(count, permalink: 'catalog')
      taxonomies = Array.new(count) { |i| taxonomy_with_root("Shop #{i}") }

      taxonomies.each_with_index do |taxonomy, index|
        Spree::Category.create!(name: "Child #{index}", taxonomy: taxonomy, parent: taxonomy.root)
      end

      # Clear store_id first — that is the genuine pre-upgrade state, and it is what
      # keeps these rows out of the store-scoped index while we set up the collision.
      Spree::Category.unscoped.update_all(store_id: nil)

      taxonomies.each do |taxonomy|
        Spree::Category.unscoped.where(id: taxonomy.root.id).update_all(permalink: permalink)
      end

      taxonomies
    end

    def permalinks
      Spree::Category.unscoped.pluck(:permalink).compact
    end

    it 'completes instead of aborting on the store-scoped unique index' do
      build_colliding_roots(2)

      expect { subject.invoke }.not_to raise_error
      expect(permalinks).to include('catalog', 'catalog-shop-1')
    end

    it 'gives every category a distinct permalink when more than two collide' do
      build_colliding_roots(3)
      subject.invoke

      expect(permalinks.uniq.size).to eq(permalinks.size)
    end

    it 'leaves categories with distinct permalinks alone' do
      taxonomy = taxonomy_with_root('Solo')
      # A child keeps the root alive past the childless-root sweep.
      Spree::Category.create!(name: 'Child', taxonomy: taxonomy, parent: taxonomy.root)
      Spree::Category.unscoped.where(id: taxonomy.root.id).update_all(permalink: 'untouched')

      subject.invoke

      expect(permalinks).to include('untouched')
    end

    it 'leaves the rewritten permalinks untouched on a second run' do
      build_colliding_roots(2)
      subject.invoke
      snapshot = Spree::Category.unscoped.order(:id).pluck(:id, :name, :permalink, :store_id)

      subject.reenable
      subject.invoke

      expect(Spree::Category.unscoped.order(:id).pluck(:id, :name, :permalink, :store_id)).to eq(snapshot)
    end
  end
end
