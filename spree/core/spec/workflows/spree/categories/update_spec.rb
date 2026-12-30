require 'spec_helper'

RSpec.describe Spree::Categories::Update do
  let(:store) { @default_store }
  let!(:pos) { Spree::Channel.create!(store: store, name: 'POS', code: 'pos') }
  let(:category) do
    Spree::Category.create!(name: 'Category 1', store: store).tap do |category|
      store.channels.publish_records(Spree::Category, category.id)
    end
  end

  it 'updates the category and its publications together' do
    result = described_class.call(category: category, attributes: { name: 'Renamed', publications: [{ channel_id: pos.prefixed_id }] })

    expect(result).to be_success
    expect(category.reload).to have_attributes(name: 'Renamed')
    expect(category.channels).to contain_exactly(pos)
  end

  it 'changes nothing when the category does not save' do
    result = described_class.call(category: category, attributes: { name: '', publications: [] })

    expect(result).to be_failure
    expect(category.reload.channels).to contain_exactly(store.default_channel, pos)
  end

  describe 'hooks' do
    before { Spree.hooks.clear! }
    after { Spree.hooks.clear! }

    it 'lets a validate handler refuse the edit before it is written' do
      Spree.hooks.register('categories.update.validate') { |flow| flow.reject!('No edits today') }

      result = described_class.call(category: category, attributes: { name: 'Renamed' })

      expect(result).to be_failure
      expect(category.reload.name).not_to eq('Renamed')
    end
  end
end
