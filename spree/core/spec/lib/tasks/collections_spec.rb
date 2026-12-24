require 'spec_helper'
require 'rake'

describe 'spree:collections' do
  use_record_fixtures

  before(:all) do
    Rake::Task.define_task(:environment)
    load Spree::Core::Engine.root.join('lib', 'tasks', 'collections.rake')
  end

  let(:store) { @default_store }

  describe 'backfill_publications' do
    subject(:task) { Rake::Task['spree:collections:backfill_publications'] }

    before { task.reenable }

    let!(:pos) { Spree::Channel.create!(store: store, name: 'POS', code: 'pos') }
    let!(:retired) { Spree::Channel.create!(store: store, name: 'Retired', code: 'retired', active: false) }
    let!(:unpublished) { Spree::Collection.create!(name: 'Collection 1', store: store) }
    let!(:published_on_pos) do
      Spree::Collection.create!(
        name: 'Collection 2',
        store: store
      ).tap { |collection| pos.publish_records(Spree::Collection, collection.id) }
    end

    it 'puts collections without a publication on every active channel' do
      expect { task.invoke }.to output(/Published 1 collection/).to_stdout

      expect(unpublished.reload.channels).to contain_exactly(store.default_channel, pos)
    end

    it 'leaves collections that already have a publication alone' do
      expect { task.invoke }.to output.to_stdout

      expect(published_on_pos.reload.channels).to contain_exactly(pos)
    end
  end

  describe 'backfill_membership_sources' do
    subject(:task) { Rake::Task['spree:collections:backfill_membership_sources'] }

    before { task.reenable }

    let(:automatic) do
      Spree::Collection.create!(
        name: 'Automatic Collection 1',
        automatic: true,
        rules_match_policy: 'all',
        store: store
      )
    end
    let(:manual) { Spree::Collection.create!(name: 'Collection 3', store: store) }
    let!(:legacy_rule_row) do
      Spree::ProductCollection.create!(
        product: spree_products(:shirt),
        source: 'manual',
        collection: automatic
      ).tap { |row| row.update_columns(source: nil) }
    end
    let!(:legacy_manual_row) do
      Spree::ProductCollection.create!(
        product: spree_products(:cap),
        source: 'manual',
        collection: manual
      ).tap { |row| row.update_columns(source: nil) }
    end
    let!(:named_row) { Spree::ProductCollection.create!(product: spree_products(:belt), source: 'manual', collection: automatic) }

    it 'marks rows of automatic collections as rule and the rest as manual' do
      expect { task.invoke }.to output(/1 membership\(s\) as rule and 1 as manual/).to_stdout

      expect(legacy_rule_row.reload.source).to eq('rule')
      expect(legacy_manual_row.reload.source).to eq('manual')
      expect(named_row.reload.source).to eq('manual')
    end
  end
end
