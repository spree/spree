require 'spec_helper'

RSpec.describe Spree::Collections::Update do
  let(:store) { @default_store }
  let!(:pos) { Spree::Channel.create!(store: store, name: 'POS', code: 'pos') }
  let(:collection) do
    Spree::Collection.create!(name: 'Collection 1', store: store).tap do |collection|
      store.channels.publish_records(Spree::Collection, collection.id)
    end
  end

  it 'updates the collection and its publications together' do
    result = described_class.call(collection: collection, attributes: { name: 'Renamed', publications: [{ channel_id: pos.prefixed_id }] })

    expect(result).to be_success
    expect(collection.reload).to have_attributes(name: 'Renamed')
    expect(collection.channels).to contain_exactly(pos)
  end

  it 'changes nothing when the collection does not save' do
    result = described_class.call(collection: collection, attributes: { name: '', publications: [] })

    expect(result).to be_failure
    expect(collection.reload.channels).to contain_exactly(store.default_channel, pos)
  end

  it 'saves a rules set with the collection, or not at all' do
    rules = [{ type: 'tag', value: 'sale', match_policy: 'is_equal_to' }]
    result = described_class.call(collection: collection, attributes: { name: '', rules: rules })

    expect(result).to be_failure
    expect(collection.reload.rules).to be_empty
  end

  describe 'hooks' do
    before { Spree.hooks.clear! }
    after { Spree.hooks.clear! }

    it 'lets a validate handler refuse the edit before it is written' do
      Spree.hooks.register('collections.update.validate') { |flow| flow.reject!('No edits today') }

      result = described_class.call(collection: collection, attributes: { name: 'Renamed' })

      expect(result).to be_failure
      expect(collection.reload.name).not_to eq('Renamed')
    end
  end
end
