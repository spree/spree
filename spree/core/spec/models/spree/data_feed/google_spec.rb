require 'spec_helper'

describe Spree::DataFeed::Google, type: :model do
  let(:store) do
    Spree::Store.create!(
      name: 'Other Store 1',
      code: 'other-1',
      mail_from_address: 'no-reply@example.com',
      default_currency: 'USD',
      supported_currencies: 'USD,EUR,GBP',
      url: 'http://store.test'
    )
  end

  describe '#create' do
    context 'when slug is not provided' do
      let(:data_feed) { Spree::DataFeed::Google.create!(name: 'test', active: true, store: store, slug: nil) }

      it 'generates slug automatically' do
        expect(data_feed.slug).not_to be_empty
      end
    end

    context 'when slug is provided' do
      let(:data_feed) { Spree::DataFeed::Google.create!(name: 'test', active: true, store: store, slug: 'test-slug') }

      it 'uses the slug provided' do
        expect(data_feed.slug).to eq('test-slug')
      end
    end
  end

  describe '#file_targets' do
    let(:data_feed) { Spree::DataFeed::Google.create!(name: 'test', active: true, store: store) }
    let!(:europe) do
      Spree::Market.create!(
        store: store,
        name: 'Europe',
        currency: 'EUR',
        countries: [Spree::Country.by_iso('DE')],
        default_locale: 'de',
        supported_locales: %w[de fr]
      )
    end

    it 'has a file for every market and every language the market supports' do
      targets = data_feed.file_targets.map { |market, locale| [market.id, locale] }

      expect(targets).to contain_exactly(
        *store.default_market.supported_locales_list.map { |locale| [store.default_market.id, locale] },
        [europe.id, 'de'], [europe.id, 'fr']
      )
    end

    it 'leaves out a deleted market' do
      europe.destroy!

      expect(data_feed.file_targets.map(&:first)).not_to include(europe)
    end
  end

  describe '#formatted_url' do
    let(:data_feed) { Spree::DataFeed::Google.create!(name: 'test', active: true, store: store, slug: 'test-feed') }

    before do
      allow(Rails.application.routes).to receive(:default_url_options).and_return(protocol: 'http', port: nil)
    end

    it 'returns the deprecated keyless url, with a warning' do
      expect(Spree::Deprecation).to receive(:warn).with(/removed in Spree 6.5/)

      expect(data_feed.formatted_url).to eq('http://store.test/api/v3/store/feeds/test-feed.xml')
    end
  end
end
