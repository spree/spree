require 'spec_helper'

RSpec.describe Spree::Collection, type: :model do
  let(:store) { @default_store }

  describe 'permalink generation' do
    it 'derives a url-safe permalink from the name' do
      expect(create(:collection, name: 'Summer Sale').permalink).to eq('summer-sale')
    end

    it 'keeps an explicit permalink' do
      expect(create(:collection, name: 'Summer Sale', permalink: 'custom').permalink).to eq('custom')
    end

    it 'supports non-latin characters' do
      expect(create(:collection, name: '你好').permalink).to eq('ni-hao')
    end
  end

  describe 'permalink uniqueness + slug history (FriendlyId)' do
    it 'allows the same permalink in different stores' do
      other = create(:store)
      create(:collection, name: 'Summer', store: store)

      expect(build(:collection, name: 'Summer', store: other)).to be_valid
    end

    it 'rejects a duplicate permalink within the same store (errors, does not auto-suffix)' do
      create(:collection, name: 'Summer', store: store)
      duplicate = build(:collection, name: 'Summer', store: store)

      expect(duplicate).not_to be_valid
      expect(duplicate.errors[:permalink]).to be_present
    end

    it 'keeps an old permalink resolving after a rename (use: :history)' do
      collection = create(:collection, name: 'Summer', store: store)
      old_permalink = collection.permalink
      collection.update!(permalink: 'winter')

      expect(described_class.friendly.find(old_permalink)).to eq(collection)
      expect(collection.reload.permalink).to eq('winter')
    end
  end

  describe '.find_from_permalink_history!' do
    let!(:collection) { create(:collection, name: 'Summer', store: store).tap { |record| record.update!(permalink: 'winter') } }

    it 'finds the collection that used the permalink, within the scope' do
      expect(store.collections.find_from_permalink_history!('summer')).to eq(collection)
    end

    it 'misses outside the scope' do
      expect { create(:store).collections.find_from_permalink_history!('summer') }.to raise_error(ActiveRecord::RecordNotFound)
      expect { store.collections.find_from_permalink_history!('autumn') }.to raise_error(ActiveRecord::RecordNotFound)
    end
  end

  describe '.from_permalink_history' do
    let!(:collection) { create(:collection, name: 'Summer', store: store).tap { |record| record.update!(permalink: 'winter') } }
    let!(:other) { create(:collection, name: 'Spring', store: store).tap { |record| record.update!(permalink: 'autumn') } }

    it 'answers each permalink found with its collection, within the scope' do
      expect(store.collections.from_permalink_history(%w[summer spring missing])).to eq('summer' => collection, 'spring' => other)
      expect(create(:store).collections.from_permalink_history(%w[summer])).to eq({})
    end
  end

  describe '#rules=' do
    let(:collection) { create(:automatic_collection, store: store) }
    let(:category) { create(:category, store: store) }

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
      rule = create(:tag_collection_rule, collection: collection, value: 'sale', match_policy: 'is_equal_to')

      collection.update!(rules: [{ id: rule.prefixed_id, type: 'category', value: category.prefixed_id, match_policy: 'is_equal_to' }])

      new_rule = collection.reload.rules.sole
      expect(new_rule).to be_a(Spree::CollectionRules::Category)
      expect(new_rule.value).to eq(category.id.to_s)
      expect(Spree::CollectionRule.exists?(rule.id)).to be(false)
    end
  end

  describe '#publications=' do
    let(:collection) { create(:collection, :unpublished, store: store) }
    let!(:pos) { create(:channel, store: store, name: 'POS', code: 'pos') }

    it 'replaces the publication set' do
      collection.update!(publications: [{ channel_id: store.default_channel.prefixed_id }])

      collection.update!(publications: [{ channel_id: pos.prefixed_id, published_at: 1.day.from_now }])

      expect(collection.reload.channels).to contain_exactly(pos)
      expect(collection.publications.published).to be_empty
    end

    it 'raises for a channel of another store and keeps the set as it was' do
      collection.update!(publications: [{ channel_id: store.default_channel.prefixed_id }])
      foreign = create(:channel, store: create(:store))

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
    collection = create(:collection, store: store)

    expect(collection.update(publications: [{ published_at: 1.day.from_now }])).to be(false)
    expect(collection.reload.publications).not_to be_empty
  end

  it 'reports an invalid publication window on the collection' do
    collection = create(:collection, :unpublished, store: store)

    saved = collection.update(publications: [{ channel_id: store.default_channel.prefixed_id,
                                               published_at: 2.days.from_now, unpublished_at: 1.day.from_now }])

    expect(saved).to be(false)
    expect(collection.errors[:'publications.unpublished_at']).to be_present
    expect(collection.reload.publications).to be_empty
  end

  it 'drops its promotion rule links when destroyed' do
    collection = create(:collection, store: store)
    rule = Spree::Promotion::Rules::Collection.create!(promotion: create(:promotion, store: store), collection_ids: [collection.id])

    collection.destroy!

    expect(rule.reload.collection_ids).to be_empty
  end

  describe '.published_on' do
    it 'lists collections live on the channel' do
      live = create(:collection, store: store)
      hidden = create(:collection, :unpublished, store: store)

      expect(described_class.published_on(store.default_channel)).to include(live)
      expect(described_class.published_on(store.default_channel)).not_to include(hidden)
    end
  end

  describe 'validations' do
    it 'rejects an unknown sort_order' do
      collection = build(:collection, sort_order: 'nonsense')

      expect(collection).not_to be_valid
      expect(collection.errors[:sort_order]).to be_present
    end

    it 'rejects an unknown rules_match_policy' do
      collection = build(:collection, rules_match_policy: 'nonsense')

      expect(collection).not_to be_valid
      expect(collection.errors[:rules_match_policy]).to be_present
    end
  end

  describe '#manual? / #manual_sort_order?' do
    it { expect(build(:collection).manual?).to be(true) }
    it { expect(build(:automatic_collection).manual?).to be(false) }
    it { expect(build(:collection, sort_order: 'manual').manual_sort_order?).to be(true) }
    it { expect(build(:collection, sort_order: 'price asc').manual_sort_order?).to be(false) }
  end

  describe 'scopes' do
    let!(:manual) { create(:collection) }
    let!(:automatic) { create(:automatic_collection) }

    it 'partitions manual and automatic collections' do
      expect(described_class.manual).to include(manual)
      expect(described_class.manual).not_to include(automatic)
      expect(described_class.automatic).to include(automatic)
      expect(described_class.automatic).not_to include(manual)
    end
  end

  describe 'description' do
    it 'round-trips rich text' do
      collection = create(:collection, description: '<p>Hello <strong>world</strong></p>')

      expect(collection.reload.description).to eq('<p>Hello <strong>world</strong></p>')
      expect(Spree::RichTextHelper.to_plain_text(collection.description)).to eq('Hello world')
    end

    it 'sanitizes on write' do
      collection = create(:collection, description: '<p>ok</p><script>alert(1)</script>')

      expect(collection.reload.description).to eq('<p>ok</p>')
    end
  end

  describe 'automatic regeneration callback' do
    let(:collection) { create(:automatic_collection) }

    before { create(:tag_collection_rule, collection: collection, value: 'sale') }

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
      manual = create(:collection)

      expect { manual.update!(name: 'Renamed') }.not_to have_enqueued_job(Spree::Collections::RegenerateProductsJob)
    end
  end

  describe '#products_matching_rules' do
    context 'when the collection is manual' do
      let(:collection) { create(:collection) }

      it 'returns nothing' do
        expect(collection.products_matching_rules).to be_empty
      end
    end

    context 'when the collection is automatic with no rules' do
      let(:collection) { create(:automatic_collection) }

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
      let!(:sale_product) { create(:product, tags: [sale_tag]) }
      let!(:both_product) { create(:product, tags: [sale_tag, new_tag]) }
      let!(:new_product) { create(:product, tags: [new_tag]) }

      context 'with the "all" match policy' do
        let(:collection) { create(:automatic_collection) }

        it 'matches products carrying every tag' do
          create(:tag_collection_rule, :is_equal_to, collection: collection, value: 'sale')
          create(:tag_collection_rule, :is_equal_to, collection: collection, value: 'new')

          expect(collection.reload.products_matching_rules).to contain_exactly(both_product)
        end
      end

      context 'with the "any" match policy' do
        let(:collection) { create(:automatic_collection, :any_match_policy) }

        it 'matches products carrying any tag' do
          create(:tag_collection_rule, :is_equal_to, collection: collection, value: 'sale')
          create(:tag_collection_rule, :is_equal_to, collection: collection, value: 'new')

          expect(collection.reload.products_matching_rules).to contain_exactly(sale_product, both_product, new_product)
        end
      end
    end

    context 'when the collection has a sale rule' do
      before { allow(collection).to receive(:regenerate_products) }

      let(:collection) { create(:automatic_collection) }
      let!(:on_sale) { create(:product, price: 10, compare_at_price: 12) }
      let!(:not_on_sale) { create(:product, price: 10) }

      it 'matches products on sale in the store currency' do
        create(:sale_collection_rule, :is_equal_to, collection: collection)

        expect(collection.reload.products_matching_rules).to contain_exactly(on_sale)
      end

      it 'treats contains like is_equal_to (on sale)' do
        create(:sale_collection_rule, :contains, collection: collection)

        expect(collection.reload.products_matching_rules).to contain_exactly(on_sale)
      end

      it 'treats does_not_contain like is_not_equal_to (not on sale)' do
        create(:sale_collection_rule, :does_not_contain, collection: collection)

        expect(collection.reload.products_matching_rules).to contain_exactly(not_on_sale)
      end
    end
  end

  describe '#slug / #slug=' do
    it 'reads the permalink' do
      expect(create(:collection, name: 'Summer Sale').slug).to eq('summer-sale')
    end

    it 'writes through to the permalink' do
      collection = build(:collection)
      collection.slug = 'custom-slug'

      expect(collection.permalink).to eq('custom-slug')
    end
  end

  describe '#regenerate_products' do
    let(:collection) { create(:automatic_collection) }
    let!(:sale_product) { create(:product, tag_list: 'sale') }

    before do
      create(:tag_collection_rule, :is_equal_to, collection: collection, value: 'sale')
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
    let(:collection) { create(:automatic_collection) }

    subject(:reloaded_collection) { Spree::Collection.find(collection.id) }

    # Regeneration runs in the background; these examples read its result.
    around { |example| perform_enqueued_jobs(only: Spree::Collections::RegenerateProductsJob) { example.run } }

    it 'applies rules left on a collection that was manual before 6.1 once they are written again, unchanged' do
      rule = create(:tag_collection_rule, :is_equal_to, collection: collection, value: 'coffee')
      coffee = create(:product, tag_list: 'coffee')
      collection.update_columns(automatic: false)

      reloaded_collection.update!(rules: [{ id: rule.prefixed_id, value: 'coffee', match_policy: 'is_equal_to' }])

      expect(collection.reload).to be_automatic
      expect(collection.products).to contain_exactly(coffee)
    end

    it 'removes every rule with an empty set, in the save and not before it' do
      create(:tag_collection_rule, :is_equal_to, collection: collection, value: 'coffee')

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
      rule = create(:tag_collection_rule, :is_equal_to, collection: collection, value: 'sale')

      reloaded_collection.rules = [{ id: rule.prefixed_id, value: 'clearance', match_policy: 'contains' }]
      reloaded_collection.save!

      expect(rule.reload.value).to eq('clearance')
      expect(rule.match_policy).to eq('contains')
    end

    it 'rematches the products when a rule changes type in place' do
      on_sale = create(:product, price: 10, compare_at_price: 12)
      coffee_products = create_list(:product, 3, tag_list: 'coffee')
      rule = create(:sale_collection_rule, :is_equal_to, collection: collection)
      expect(collection.reload.products).to contain_exactly(on_sale)

      reloaded_collection.rules = [{ id: rule.prefixed_id, type: 'tag', value: 'coffee', match_policy: 'contains' }]
      reloaded_collection.save!

      # A new type replaces the rule, so the new class decodes its own value.
      expect(collection.reload.rules.map(&:class)).to eq([Spree::CollectionRules::Tag])
      expect(collection.products).to match_array(coffee_products)
    end

    it 'rematches the products when only the rule type changes' do
      on_sale = create(:product, price: 10, compare_at_price: 12)
      tagged_products = create_list(:product, 2, tag_list: 'true')
      rule = create(:sale_collection_rule, :is_equal_to, collection: collection)
      expect(collection.reload.products).to contain_exactly(on_sale)

      reloaded_collection.rules = [{ id: rule.prefixed_id, type: 'tag', value: 'true', match_policy: 'is_equal_to' }]
      reloaded_collection.save!

      expect(collection.reload.products).to match_array(tagged_products)
    end

    it 'rematches the products when another rule saved before it changes value' do
      collection.update!(rules_match_policy: 'any')
      on_sale = create(:product, price: 10, compare_at_price: 12)
      coffee_products = create_list(:product, 2, tag_list: 'coffee')
      tea_products = create_list(:product, 2, tag_list: 'tea')
      tag_rule = create(:tag_collection_rule, :is_equal_to, collection: collection, value: 'tea')
      sale_rule = create(:sale_collection_rule, :is_equal_to, collection: collection)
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
      keep = create(:tag_collection_rule, :is_equal_to, collection: collection, value: 'sale')
      drop = create(:tag_collection_rule, :is_equal_to, collection: collection, value: 'new')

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
      rule = build(:tag_collection_rule, :is_equal_to, value: 'sale')

      reloaded_collection.rules = [rule]

      expect(reloaded_collection.rules).to contain_exactly(rule)
    end
  end
end
