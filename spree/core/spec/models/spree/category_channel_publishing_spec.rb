require 'spec_helper'

RSpec.describe Spree::Category, 'channel publishing', type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:channel) { store.default_channel }
  let!(:pos) { Spree::Channel.create!(store: store, code: 'pos', name: 'POS') }

  # Live on both channels, as the create workflow leaves a category.
  def create_category(**attributes)
    publications = [channel, pos].map { |published_on| { channel_id: published_on.prefixed_id } }
    Spree::Category.create!(store: store, publications: publications, **attributes)
  end

  describe '.published_on' do
    let!(:parent) { create_category(name: 'Category 1') }
    let!(:child) { create_category(name: 'Category 2', parent: parent) }
    let!(:grandchild) { create_category(name: 'Category 3', parent: child) }

    it 'returns the categories published on the channel' do
      expect(described_class.published_on(channel)).to include(parent, child, grandchild)
    end

    it 'hides the subtree of a category unpublished from the channel' do
      child.update!(publications: [{ channel_id: pos.prefixed_id }])

      expect(described_class.published_on(channel)).to include(parent)
      expect(described_class.published_on(channel)).not_to include(child, grandchild)
      expect(described_class.published_on(pos)).to include(parent, child, grandchild)
    end

    it 'names the nearest ancestor that hides a category, for each channel' do
      parent.update!(publications: [{ channel_id: pos.prefixed_id }])
      on_channel = grandchild.publication_for(channel)
      on_pos = grandchild.publication_for(pos)

      expect(on_channel.hidden_by_ancestor_id).to eq(parent.prefixed_id)
      expect(on_pos.hidden_by_ancestor_id).to be_nil
      expect(parent.publication_for(pos).hidden_by_ancestor_id).to be_nil

      child.reload.update!(publications: [{ channel_id: pos.prefixed_id }])
      expect(described_class.find(grandchild.id).publication_for(channel).hidden_by_ancestor_id).to eq(child.prefixed_id)
    end

    it 'gives a version that changes with the set of categories a channel shows' do
      before = described_class.where(store_id: store.id).published_on_version(channel)

      child.update!(publications: [{ channel_id: pos.prefixed_id }])

      expect(described_class.where(store_id: store.id).published_on_version(channel)).not_to eq(before)
      expect(described_class.where(store_id: store.id).published_on_version(nil)).to eq('0-0-')
    end

    it 'hides the subtree while an ancestor is scheduled' do
      parent.update!(publications: [{ channel_id: channel.prefixed_id, published_at: 1.day.from_now }])

      expect(described_class.published_on(channel)).not_to include(parent, child, grandchild)
    end

    it 'leaves out categories of other channels and stores' do
      expect(described_class.published_on(Spree::Channel.create!(
                                            name: 'Channel 2',
                                            code: 'channel-2',
                                            store: spree_stores(:other)
                                          ))).to be_empty
      expect(described_class.published_on(nil)).to be_empty
    end
  end

  describe 'moving a category' do
    it 'regenerates the collections whose rules read categories' do
      parent = Spree::Category.create!(name: 'Category 4', store: store)
      child = Spree::Category.create!(name: 'Category 5', store: store)
      by_category = Spree::Collection.create!(
        name: 'Automatic Collection 1',
        automatic: true,
        rules_match_policy: 'all',
        store: store
      )
      Spree::CollectionRules::Category.create!(
        match_policy: 'is_equal_to',
        collection: by_category,
        value: parent.prefixed_id,
        preferred_include_descendants: true
      )
      by_tag = Spree::Collection.create!(name: 'Automatic Collection 2', automatic: true, rules_match_policy: 'all', store: store)
      Spree::CollectionRules::Tag.create!(collection: by_tag, value: 'sale')

      expect { child.move_to_child_of(parent) }.
        to have_enqueued_job(Spree::Collections::RegenerateProductsJob).with(by_category.id).once
    end
  end

  describe '#publications=' do
    let(:category) { create_category(name: 'Category 6') }

    it 'unpublishes the channels left out' do
      category.update!(publications: [{ channel_id: pos.prefixed_id }])

      expect(category.reload.channels).to contain_exactly(pos)
    end

    it 'raises for a channel of another store and keeps the publications' do
      foreign = Spree::Channel.create!(name: 'Channel 3', code: 'channel-3', store: spree_stores(:other))

      expect { category.update(publications: [{ channel_id: foreign.prefixed_id }]) }.to raise_error(ActiveRecord::RecordNotFound)
      expect(category.reload.channels).to contain_exactly(channel, pos)
    end

    it 'changes nothing when the save fails' do
      expect(category.update(name: '', publications: [])).to be(false)
      expect(category.reload.channels).to contain_exactly(channel, pos)
    end

    it 'refuses a row without a channel and keeps the publications' do
      expect(category.update(publications: [{ published_at: 1.day.from_now }])).to be(false)
      expect(category.reload.channels).to contain_exactly(channel, pos)
    end
  end

  describe '.backfill_publications' do
    it 'publishes categories without a publication on every active channel, once' do
      unpublished = Spree::Category.create!(name: 'Category 7', store: store)
      pos_only = Spree::Category.create!(name: 'Category 8', store: store, publications: [{ channel_id: pos.prefixed_id }])

      expect(described_class.backfill_publications).to eq(1)
      expect(unpublished.reload.channels).to contain_exactly(channel, pos)
      expect(pos_only.reload.channels).to contain_exactly(pos)
      expect(described_class.backfill_publications).to eq(0)
    end
  end
end
