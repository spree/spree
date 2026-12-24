require 'spec_helper'

RSpec.describe Spree::Publications::AnnounceJob do
  use_record_fixtures :catalog

  let(:store) { @default_store }

  it 'sends the events of product, category and collection windows that opened since they were written' do
    sent = []
    [Spree::Product, Spree::Category, Spree::Collection].each do |model|
      allow_any_instance_of(model).to receive(:publish_event) { |_record, name, *| sent << name }
    end
    pos = Spree::Channel.create!(store: store, name: 'POS', code: 'pos')
    spree_products(:shirt).product_publications.create!(channel: pos, published_at: 1.hour.from_now)
    Spree::CategoryPublication.create!(
      channel: Spree::Channel.create!(name: 'Channel 2', code: 'channel-2'),
      category: Spree::Category.create!(name: 'Category 1', store: store),
      published_at: 1.hour.from_now
    )
    Spree::CollectionPublication.create!(
      channel: Spree::Channel.create!(name: 'Channel 3', code: 'channel-3'),
      collection: Spree::Collection.create!(name: 'Collection 1', store: store),
      published_at: 1.hour.from_now
    )
    sent.clear

    described_class.perform_now
    expect(sent).to be_empty

    travel_to(2.hours.from_now) { described_class.perform_now }
    expect(sent).to contain_exactly('product.published', 'category.published', 'collection.published')
  end

  it 'announces a bulk publish on the channels it names, and ignores a class it does not know' do
    sent = []
    allow_any_instance_of(Spree::Collection).to receive(:publish_event) { |_record, name, *| sent << name }
    collection = Spree::Collection.create!(name: 'Collection 2', store: store)
    store.default_channel.publish_records(Spree::Collection, [collection.id])

    described_class.perform_now('Spree::Store', [store.default_channel.id])
    expect(sent).to be_empty

    described_class.perform_now('Spree::CollectionPublication', [store.default_channel.id])
    expect(sent).to eq(['collection.published'])
  end
end
