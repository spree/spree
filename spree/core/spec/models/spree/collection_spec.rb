require 'spec_helper'

RSpec.describe Spree::Collection, type: :model do
  use_record_fixtures

  let(:store) { @default_store }

  describe 'permalink generation' do
    it 'derives a url-safe permalink from the name' do
      expect(Spree::Collection.create!(name: 'Summer Sale').permalink).to eq('summer-sale')
    end

    it 'keeps an explicit permalink' do
      expect(Spree::Collection.create!(name: 'Summer Sale', permalink: 'custom').permalink).to eq('custom')
    end

    it 'supports non-latin characters' do
      expect(Spree::Collection.create!(name: '你好').permalink).to eq('ni-hao')
    end
  end

  describe 'permalink uniqueness + slug history (FriendlyId)' do
    it 'allows the same permalink in different stores' do
      other = spree_stores(:other)
      Spree::Collection.create!(name: 'Summer', store: store)

      expect(Spree::Collection.new(name: 'Summer', store: other)).to be_valid
    end

    it 'rejects a duplicate permalink within the same store (errors, does not auto-suffix)' do
      Spree::Collection.create!(name: 'Summer', store: store)
      duplicate = Spree::Collection.new(name: 'Summer', store: store)

      expect(duplicate).not_to be_valid
      expect(duplicate.errors[:permalink]).to be_present
    end

    it 'keeps an old permalink resolving after a rename (use: :history)' do
      collection = Spree::Collection.create!(name: 'Summer', store: store)
      old_permalink = collection.permalink
      collection.update!(permalink: 'winter')

      expect(described_class.friendly.find(old_permalink)).to eq(collection)
      expect(collection.reload.permalink).to eq('winter')
    end
  end

  describe '.find_from_permalink_history!' do
    let!(:collection) do
      Spree::Collection.create!(
        name: 'Summer',
        store: store
      ).tap { |record| record.update!(permalink: 'winter') }
    end

    it 'finds the collection that used the permalink, within the scope' do
      expect(store.collections.find_from_permalink_history!('summer')).to eq(collection)
    end

    it 'misses outside the scope' do
      expect { spree_stores(:other).collections.find_from_permalink_history!('summer') }.to raise_error(ActiveRecord::RecordNotFound)
      expect { store.collections.find_from_permalink_history!('autumn') }.to raise_error(ActiveRecord::RecordNotFound)
    end
  end

  describe '.from_permalink_history' do
    let!(:collection) do
      Spree::Collection.create!(
        name: 'Summer',
        store: store
      ).tap { |record| record.update!(permalink: 'winter') }
    end
    let!(:other) { Spree::Collection.create!(name: 'Spring', store: store).tap { |record| record.update!(permalink: 'autumn') } }

    it 'answers each permalink found with its collection, within the scope' do
      expect(store.collections.from_permalink_history(%w[summer spring missing])).to eq('summer' => collection, 'spring' => other)
      expect(spree_stores(:other).collections.from_permalink_history(%w[summer])).to eq({})
    end
  end

  describe '#rules=' do
    let(:collection) do
      Spree::Collection.create!(
        name: 'Automatic Collection 1',
        automatic: true,
        rules_match_policy: 'all',
        store: store
      )
    end
    let(:category) { Spree::Category.create!(name: 'Category 1', store: store) }

    it 'writes preferences through the rule type schema' do
      collection.update!(rules: [{ type: 'category', value: category.prefixed_id, match_policy: 'is_equal_to',
                                   preferences: { include_descendants: true } }])

      expect(collection.reload.rules.sole.preferred_include_descendants).to be(true)
      expect {
        collection.update(rules: [{ type: 'category', value: category.prefixed_id, match_policy: 'is_equal_to',
                                    preferences: { include_descendants: 'false' } }])
      }.to raise_error(Spree::Preferences::InvalidPreferences)
    end

    it 'refuses preferences the rule type does not declare' do
      expect {
        collection.update(rules: [{ type: 'category', value: category.prefixed_id, match_policy: 'is_equal_to', preferences: { foo: 1 } }])
      }.to raise_error(Spree::Preferences::InvalidPreferences)
    end

    it 'replaces a rule whose type changes, so the new type reads its own value' do
      rule = Spree::CollectionRules::Tag.create!(collection: collection, value: 'sale', match_policy: 'is_equal_to')

      collection.update!(rules: [{ id: rule.prefixed_id, type: 'category', value: category.prefixed_id, match_policy: 'is_equal_to' }])

      new_rule = collection.reload.rules.sole
      expect(new_rule).to be_a(Spree::CollectionRules::Category)
      expect(new_rule.value).to eq(category.id.to_s)
      expect(Spree::CollectionRule.exists?(rule.id)).to be(false)
    end
  end

  describe '#publications=' do
    let(:collection) { Spree::Collection.create!(name: 'Collection 12', store: store) }
    let!(:pos) { Spree::Channel.create!(store: store, name: 'POS', code: 'pos') }

    it 'replaces the publication set' do
      collection.update!(publications: [{ channel_id: store.default_channel.prefixed_id }])

      collection.update!(publications: [{ channel_id: pos.prefixed_id, published_at: 1.day.from_now }])

      expect(collection.reload.channels).to contain_exactly(pos)
      expect(collection.publications.published).to be_empty
    end

    it 'raises for a channel of another store and keeps the set as it was' do
      collection.update!(publications: [{ channel_id: store.default_channel.prefixed_id }])
      foreign = Spree::Channel.create!(name: 'Channel 2', code: 'channel-2', store: spree_stores(:other))

      expect { collection.update(publications: [{ channel_id: foreign.prefixed_id }]) }.to raise_error(ActiveRecord::RecordNotFound)
      expect(collection.reload.channels).to contain_exactly(store.default_channel)
    end

    it 'raises for a publication id the collection does not have' do
      collection.update!(publications: [{ channel_id: store.default_channel.prefixed_id }])

      expect { collection.update(publications: [{ id: 'cpub_missing' }]) }.to raise_error(ActiveRecord::RecordNotFound)
      expect(collection.reload.channels).to contain_exactly(store.default_channel)
    end

    it 'reads two rows for one channel as one publication, the later window winning' do
      opens = 1.day.from_now.change(usec: 0)

      collection.update!(publications: [{ channel_id: pos.prefixed_id }, { channel_id: pos.prefixed_id, published_at: opens }])

      expect(collection.reload.publications.map { |publication| [publication.channel, publication.published_at] }).to eq([[pos, opens]])
    end

    it 'keeps a publication a set names after an earlier set that never saved left it out' do
      collection.update!(publications: [{ channel_id: store.default_channel.prefixed_id }])

      expect(collection.update(name: '', publications: [])).to be(false)
      collection.update!(name: 'Summer', publications: [{ channel_id: store.default_channel.prefixed_id }])

      expect(collection.reload.channels).to contain_exactly(store.default_channel)
    end

    it 'changes nothing when the save fails' do
      collection.update!(publications: [{ channel_id: store.default_channel.prefixed_id }])

      expect(collection.update(name: '', publications: [])).to be(false)
      expect(collection.reload.channels).to contain_exactly(store.default_channel)
    end
  end

  it 'refuses a publication without a channel instead of unpublishing everywhere' do
    collection = Spree::Collection.create!(name: 'Collection 13', store: store, publications: [{ channel_id: store.default_channel.prefixed_id }])

    expect(collection.update(publications: [{ published_at: 1.day.from_now }])).to be(false)
    expect(collection.reload.publications).not_to be_empty
  end

  it 'reports an invalid publication window on the collection' do
    collection = Spree::Collection.create!(name: 'Collection 14', store: store)

    saved = collection.update(publications: [{ channel_id: store.default_channel.prefixed_id,
                                               published_at: 2.days.from_now, unpublished_at: 1.day.from_now }])

    expect(saved).to be(false)
    expect(collection.errors[:'publications.unpublished_at']).to be_present
    expect(collection.reload.publications).to be_empty
  end

  it 'drops its promotion rule links when destroyed' do
    collection = Spree::Collection.create!(name: 'Collection 15', store: store)
    rule = Spree::Promotion::Rules::Collection.create!(promotion: Spree::Promotion.create!(
      name: 'Promo',
      code: 'CODE-1',
      starts_at: 1.hour.ago,
      store: store
    ), collection_ids: [collection.id])

    collection.destroy!

    expect(rule.reload.collection_ids).to be_empty
  end

  describe '.published_on' do
    it 'lists collections live on the channel' do
      live = Spree::Collection.create!(name: 'Collection 16', store: store, publications: [{ channel_id: store.default_channel.prefixed_id }])
      hidden = Spree::Collection.create!(name: 'Collection 17', store: store)

      expect(described_class.published_on(store.default_channel)).to include(live)
      expect(described_class.published_on(store.default_channel)).not_to include(hidden)
    end
  end

  describe 'validations' do
    it 'rejects an unknown sort_order' do
      collection = Spree::Collection.new(name: 'Collection 18', sort_order: 'nonsense')

      expect(collection).not_to be_valid
      expect(collection.errors[:sort_order]).to be_present
    end

    it 'rejects an unknown rules_match_policy' do
      collection = Spree::Collection.new(name: 'Collection 19', rules_match_policy: 'nonsense')

      expect(collection).not_to be_valid
      expect(collection.errors[:rules_match_policy]).to be_present
    end
  end

  describe '#manual? / #manual_sort_order?' do
    it { expect(Spree::Collection.new(name: 'Collection 20').manual?).to be(true) }
    it {
      expect(Spree::Collection.new(
        name: 'Automatic Collection 2',
        automatic: true,
        rules_match_policy: 'all'
      ).manual?).to be(false)
    }
    it { expect(Spree::Collection.new(name: 'Collection 21', sort_order: 'manual').manual_sort_order?).to be(true) }
    it { expect(Spree::Collection.new(name: 'Collection 22', sort_order: 'price asc').manual_sort_order?).to be(false) }
  end

  describe 'scopes' do
    let!(:manual) { Spree::Collection.create!(name: 'Collection 23') }
    let!(:automatic) { Spree::Collection.create!(name: 'Automatic Collection 3', automatic: true, rules_match_policy: 'all') }

    it 'partitions manual and automatic collections' do
      expect(described_class.manual).to include(manual)
      expect(described_class.manual).not_to include(automatic)
      expect(described_class.automatic).to include(automatic)
      expect(described_class.automatic).not_to include(manual)
    end
  end

  describe 'description' do
    it 'round-trips rich text' do
      collection = Spree::Collection.create!(name: 'Collection 24', description: '<p>Hello <strong>world</strong></p>')

      expect(collection.reload.description).to eq('<p>Hello <strong>world</strong></p>')
      expect(Spree::RichTextHelper.to_plain_text(collection.description)).to eq('Hello world')
    end

    it 'sanitizes on write' do
      collection = Spree::Collection.create!(name: 'Collection 25', description: '<p>ok</p><script>alert(1)</script>')

      expect(collection.reload.description).to eq('<p>ok</p>')
    end
  end

  describe 'automatic regeneration callback' do
    let(:collection) { Spree::Collection.create!(name: 'Automatic Collection 4', automatic: true, rules_match_policy: 'all') }

    before { Spree::CollectionRules::Tag.create!(collection: collection, value: 'sale') }

    it 'regenerates products in the background when the match policy changes' do
      expect { collection.update!(rules_match_policy: 'any') }.
        to have_enqueued_job(Spree::Collections::RegenerateProductsJob).with(collection.id).once
    end

    it 'queues one regeneration however many rules a save changes' do
      expect do
        Spree::Collection.find(collection.id).update!(rules: [{ type: 'tag', value: 'a', match_policy: 'is_equal_to' },
                                                              { type: 'tag', value: 'b', match_policy: 'is_equal_to' }])
      end.to have_enqueued_job(Spree::Collections::RegenerateProductsJob).once
    end

    it 'does not regenerate a manual collection on an unrelated change' do
      manual = Spree::Collection.create!(name: 'Collection 26')

      expect { manual.update!(name: 'Renamed') }.not_to have_enqueued_job(Spree::Collections::RegenerateProductsJob)
    end
  end

  describe '#products_matching_rules' do
    context 'when the collection is manual' do
      let(:collection) { Spree::Collection.create!(name: 'Collection 27') }

      it 'returns nothing' do
        expect(collection.products_matching_rules).to be_empty
      end
    end

    context 'when the collection is automatic with no rules' do
      let(:collection) { Spree::Collection.create!(name: 'Automatic Collection 5', automatic: true, rules_match_policy: 'all') }

      it 'returns nothing' do
        expect(collection.products_matching_rules).to be_empty
      end
    end

    # Stub only the regeneration effect (the 1c service that wires it) so real
    # rules can persist and be read back through the association.
    context 'when the collection has tag rules' do
      before { allow(collection).to receive(:regenerate_products) }

      let(:sale_tag) { ActsAsTaggableOn::Tag.create(name: 'sale') }
      let(:new_tag) { ActsAsTaggableOn::Tag.create(name: 'new') }
      let!(:sale_product) { spree_products(:shirt).tap { |product| product.update!(tags: [sale_tag]) } }
      let!(:both_product) { spree_products(:cap).tap { |product| product.update!(tags: [sale_tag, new_tag]) } }
      let!(:new_product) { spree_products(:belt).tap { |product| product.update!(tags: [new_tag]) } }

      context 'with the "all" match policy' do
        let(:collection) { Spree::Collection.create!(name: 'Automatic Collection 6', automatic: true, rules_match_policy: 'all') }

        it 'matches products carrying every tag' do
          Spree::CollectionRules::Tag.create!(match_policy: 'is_equal_to', collection: collection, value: 'sale')
          Spree::CollectionRules::Tag.create!(match_policy: 'is_equal_to', collection: collection, value: 'new')

          expect(collection.reload.products_matching_rules).to contain_exactly(both_product)
        end
      end

      context 'with the "any" match policy' do
        let(:collection) { Spree::Collection.create!(name: 'Automatic Collection 7', automatic: true, rules_match_policy: 'any') }

        it 'matches products carrying any tag' do
          Spree::CollectionRules::Tag.create!(match_policy: 'is_equal_to', collection: collection, value: 'sale')
          Spree::CollectionRules::Tag.create!(match_policy: 'is_equal_to', collection: collection, value: 'new')

          expect(collection.reload.products_matching_rules).to contain_exactly(sale_product, both_product, new_product)
        end
      end
    end

    context 'when the collection has a sale rule' do
      before { allow(collection).to receive(:regenerate_products) }

      let(:collection) { Spree::Collection.create!(name: 'Automatic Collection 8', automatic: true, rules_match_policy: 'all') }
      let!(:on_sale) { spree_products(:cap).tap { |product| product.update!(prices: [{ currency: 'USD', amount: 10, compare_at_amount: 12 }]) } }
      let!(:not_on_sale) { spree_products(:shirt).tap { |product| product.update!(prices: [{ currency: 'USD', amount: 10 }]) } }

      it 'matches products on sale in the store currency' do
        Spree::CollectionRules::Sale.create!(value: 'true', match_policy: 'is_equal_to', collection: collection)

        expect(collection.reload.products_matching_rules).to contain_exactly(on_sale)
      end

      it 'treats contains like is_equal_to (on sale)' do
        Spree::CollectionRules::Sale.create!(value: 'true', match_policy: 'contains', collection: collection)

        expect(collection.reload.products_matching_rules).to contain_exactly(on_sale)
      end

      it 'treats does_not_contain like is_not_equal_to (not on sale)' do
        Spree::CollectionRules::Sale.create!(value: 'true', match_policy: 'does_not_contain', collection: collection)

        matches = collection.reload.products_matching_rules.where(id: [on_sale.id, not_on_sale.id])
        expect(matches).to contain_exactly(not_on_sale)
      end
    end
  end

  describe '#slug / #slug=' do
    it 'reads the permalink' do
      expect(Spree::Collection.create!(name: 'Summer Sale').slug).to eq('summer-sale')
    end

    it 'writes through to the permalink' do
      collection = Spree::Collection.new(name: 'Collection 29')
      collection.slug = 'custom-slug'

      expect(collection.permalink).to eq('custom-slug')
    end
  end

  describe '#regenerate_products' do
    let(:collection) { Spree::Collection.create!(name: 'Automatic Collection 9', automatic: true, rules_match_policy: 'all') }
    let!(:sale_product) { spree_products(:shirt).tap { |product| product.update!(tag_list: 'sale') } }

    before do
      Spree::CollectionRules::Tag.create!(match_policy: 'is_equal_to', collection: collection, value: 'sale')
      Spree::ProductCollection.where(collection_id: collection.id).delete_all
    end

    subject(:reloaded_collection) { Spree::Collection.find(collection.id) }

    def membership_product_ids
      Spree::ProductCollection.where(collection_id: collection.id).pluck(:product_id)
    end

    it 'rebuilds the materialized membership from the rules' do
      reloaded_collection.regenerate_products

      expect(membership_product_ids).to contain_exactly(sale_product.id)
    end

    it 'clears the flag and no-ops on a second only_once call' do
      reloaded_collection.regenerate_products(only_once: true)

      expect(reloaded_collection.marked_for_regenerate_products?).to be(false)
      expect(membership_product_ids).to contain_exactly(sale_product.id)

      Spree::ProductCollection.where(collection_id: collection.id).delete_all
      reloaded_collection.regenerate_products(only_once: true)

      expect(membership_product_ids).to be_empty
    end

    it 'does nothing when not marked for regeneration' do
      reloaded_collection.marked_for_regenerate_products = false
      reloaded_collection.regenerate_products

      expect(membership_product_ids).to be_empty
    end
  end

  # The Admin API sends the full desired rule set; #rules= syncs it (build/update/destroy)
  # like Spree::OptionType#option_values=. Operate on a freshly-loaded record (as the
  # controller does via find_resource + scope_includes [:rules]) so the in-memory rule
  # set reflects current DB state.
  describe '#rules= (sync setter)' do
    let(:collection) { Spree::Collection.create!(name: 'Automatic Collection 10', automatic: true, rules_match_policy: 'all') }

    subject(:reloaded_collection) { Spree::Collection.find(collection.id) }

    # Regeneration runs in the background; these examples read its result.
    around { |example| perform_enqueued_jobs(only: Spree::Collections::RegenerateProductsJob) { example.run } }

    it 'applies rules left on a collection that was manual before 6.1 once they are written again, unchanged' do
      rule = Spree::CollectionRules::Tag.create!(match_policy: 'is_equal_to', collection: collection, value: 'coffee')
      coffee = spree_products(:shirt).tap { |product| product.update!(tag_list: 'coffee') }
      collection.update_columns(automatic: false)

      reloaded_collection.update!(rules: [{ id: rule.prefixed_id, value: 'coffee', match_policy: 'is_equal_to' }])

      expect(collection.reload).to be_automatic
      expect(collection.products).to contain_exactly(coffee)
    end

    it 'removes every rule with an empty set, in the save and not before it' do
      Spree::CollectionRules::Tag.create!(match_policy: 'is_equal_to', collection: collection, value: 'coffee')

      reloaded_collection.rules = []
      expect(collection.reload.rules).not_to be_empty

      reloaded_collection.save!
      expect(collection.reload.rules).to be_empty
      expect(collection).not_to be_automatic
    end

    it 'builds new rules from attribute hashes, selecting the STI subclass by type' do
      reloaded_collection.rules = [{ type: 'tag', value: 'sale', match_policy: 'is_equal_to' }]
      reloaded_collection.save!

      rule = reloaded_collection.reload.rules.first
      expect(reloaded_collection.rules.size).to eq(1)
      expect(rule).to be_a(Spree::CollectionRules::Tag)
      expect(rule.value).to eq('sale')
      expect(rule.match_policy).to eq('is_equal_to')
    end

    it 'updates an existing rule matched by its prefixed id' do
      rule = Spree::CollectionRules::Tag.create!(match_policy: 'is_equal_to', collection: collection, value: 'sale')

      reloaded_collection.rules = [{ id: rule.prefixed_id, value: 'clearance', match_policy: 'contains' }]
      reloaded_collection.save!

      expect(rule.reload.value).to eq('clearance')
      expect(rule.match_policy).to eq('contains')
    end

    it 'rematches the products when a rule changes type in place' do
      on_sale = spree_products(:cap).tap { |product| product.update!(prices: [{ currency: 'USD', amount: 10, compare_at_amount: 12 }]) }
      coffee_products = spree_products(:belt, :scarf, :gloves).each { |product| product.update!(tag_list: 'coffee') }
      rule = Spree::CollectionRules::Sale.create!(value: 'true', match_policy: 'is_equal_to', collection: collection)
      expect(collection.reload.products).to contain_exactly(on_sale)

      reloaded_collection.rules = [{ id: rule.prefixed_id, type: 'tag', value: 'coffee', match_policy: 'contains' }]
      reloaded_collection.save!

      # A new type replaces the rule, so the new class decodes its own value.
      expect(collection.reload.rules.map(&:class)).to eq([Spree::CollectionRules::Tag])
      expect(collection.products).to match_array(coffee_products)
    end

    it 'rematches the products when only the rule type changes' do
      on_sale = spree_products(:cap).tap { |product| product.update!(prices: [{ currency: 'USD', amount: 10, compare_at_amount: 12 }]) }
      tagged_products = spree_products(:belt, :scarf).each { |product| product.update!(tag_list: 'true') }
      rule = Spree::CollectionRules::Sale.create!(value: 'true', match_policy: 'is_equal_to', collection: collection)
      expect(collection.reload.products).to contain_exactly(on_sale)

      reloaded_collection.rules = [{ id: rule.prefixed_id, type: 'tag', value: 'true', match_policy: 'is_equal_to' }]
      reloaded_collection.save!

      expect(collection.reload.products).to match_array(tagged_products)
    end

    it 'rematches the products when another rule saved before it changes value' do
      collection.update!(rules_match_policy: 'any')
      on_sale = spree_products(:cap).tap { |product| product.update!(prices: [{ currency: 'USD', amount: 10, compare_at_amount: 12 }]) }
      coffee_products = spree_products(:belt, :scarf).each { |product| product.update!(tag_list: 'coffee') }
      tea_products = spree_products(:gloves, :boots).each { |product| product.update!(tag_list: 'tea') }
      tag_rule = Spree::CollectionRules::Tag.create!(match_policy: 'is_equal_to', collection: collection, value: 'tea')
      sale_rule = Spree::CollectionRules::Sale.create!(value: 'true', match_policy: 'is_equal_to', collection: collection)
      Spree::Collection.find(collection.id).regenerate_products
      expect(collection.reload.products).to match_array([on_sale, *tea_products])

      reloaded_collection.rules = [
        { id: tag_rule.prefixed_id, value: 'coffee', match_policy: 'is_equal_to' },
        { id: sale_rule.prefixed_id, type: 'tag', value: 'tea', match_policy: 'is_equal_to' }
      ]
      reloaded_collection.save!

      expect(collection.reload.products).to match_array(coffee_products + tea_products)
    end

    it 'destroys rules omitted from the payload' do
      keep = Spree::CollectionRules::Tag.create!(match_policy: 'is_equal_to', collection: collection, value: 'sale')
      drop = Spree::CollectionRules::Tag.create!(match_policy: 'is_equal_to', collection: collection, value: 'new')

      reloaded_collection.rules = [{ id: keep.prefixed_id, value: 'sale', match_policy: 'is_equal_to' }]
      reloaded_collection.save!

      expect(reloaded_collection.reload.rules).to contain_exactly(keep)
      expect { drop.reload }.to raise_error(ActiveRecord::RecordNotFound)
    end

    it 'refuses a rule with an unknown type, naming the accepted ones' do
      expect {
        reloaded_collection.rules = [{ type: 'Spree::CollectionRules::Tag', value: 'sale', match_policy: 'is_equal_to' }]
      }.to raise_error(Spree::Preferences::InvalidPreferences) { |error|
        expect(error.failures).to contain_exactly(hash_including(pointer: '/rules/0/type'))
        expect(error.message).to include('is not a collection rule offered here', 'tag', 'sale')
      }
    end

    it 'refuses a new rule with no type, naming the accepted ones' do
      expect {
        reloaded_collection.rules = [{ value: 'sale', match_policy: 'is_equal_to' }]
      }.to raise_error(Spree::Preferences::InvalidPreferences, %r{/rules/0/type: is required \(expected one of: .*tag})
    end

    it 'raises RecordNotFound for an unknown rule id' do
      expect {
        reloaded_collection.rules = [{ id: 'crule_nonexistent', value: 'x', match_policy: 'is_equal_to' }]
      }.to raise_error(ActiveRecord::RecordNotFound)
    end

    it 'falls back to the association writer when given CollectionRule records' do
      rule = Spree::CollectionRules::Tag.new(
        collection: Spree::Collection.create!(name: 'Collection 30'),
        match_policy: 'is_equal_to',
        value: 'sale'
      )

      reloaded_collection.rules = [rule]

      expect(reloaded_collection.rules).to contain_exactly(rule)
    end
  end
end
