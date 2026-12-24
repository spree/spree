require 'spec_helper'

RSpec.describe Spree::ProductPublication, type: :model do
  use_record_fixtures :catalog

  let(:store) { @default_store }
  let(:product) { spree_products(:shirt) }

  let(:other_store) do
    Spree::Store.create!(
      name: 'Other Store 1',
      url: 'other1.example.com',
      mail_from_address: 'no-reply@example.com',
      default_currency: 'USD',
      supported_currencies: 'USD,EUR,GBP',
      default: false,
      code: 'other'
    )
  end
  let(:other_channel) { other_store.default_channel }
  # A second channel on the *same* store as +product+, so we can build a
  # second publication against the same product without colliding with the
  # default-channel publication the product fixture comes with.
  let(:secondary_channel) { Spree::Channel.create!(store: store, code: 'pos', name: 'POS') }

  describe 'validations' do
    it 'rejects unpublished_at before published_at' do
      publication = Spree::ProductPublication.new(
        product: product,
        channel: secondary_channel,
        published_at: 1.day.from_now,
        unpublished_at: 1.hour.from_now
      )
      expect(publication).not_to be_valid
      expect(publication.errors[:unpublished_at]).to be_present
    end
  end

  describe '.published' do
    it 'includes publications with null dates' do
      publication = Spree::ProductPublication.create!(product: product, channel: secondary_channel)
      expect(described_class.published).to include(publication)
    end

    it 'excludes publications with future published_at' do
      publication = Spree::ProductPublication.create!(product: product, channel: secondary_channel, published_at: 1.day.from_now)
      expect(described_class.published).not_to include(publication)
    end

    it 'excludes publications with past unpublished_at' do
      publication = Spree::ProductPublication.create!(
        product: product,
        channel: secondary_channel,
        published_at: 2.days.ago,
        unpublished_at: 1.day.ago
      )
      expect(described_class.published).not_to include(publication)
    end
  end

  describe '#published?' do
    it 'is true when dates are nil' do
      expect(Spree::ProductPublication.new(product: product, channel: secondary_channel).published?).to be true
    end

    it 'is false when published_at is in the future' do
      publication = Spree::ProductPublication.new(product: product, channel: secondary_channel, published_at: 1.day.from_now)
      expect(publication.published?).to be false
    end

    it 'is false when unpublished_at is in the past' do
      publication = Spree::ProductPublication.new(
        product: product,
        channel: secondary_channel,
        published_at: 2.days.ago,
        unpublished_at: 1.day.ago
      )
      expect(publication.published?).to be false
    end
  end

  describe 'associations on Product' do
    it 'reaches channels through product_publications' do
      product.product_publications.create!(channel: secondary_channel)
      expect(product.reload.channels).to include(secondary_channel)
    end
  end
end
