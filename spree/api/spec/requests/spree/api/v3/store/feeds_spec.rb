# frozen_string_literal: true

require 'spec_helper'

# The keyless feed URL shipped since 5.4: deprecated, removed in 6.5.
RSpec.describe 'GET /api/v3/store/feeds/:slug.xml', type: :request do
  let(:store) { @default_store }
  let(:market) { store.default_market }
  let!(:data_feed) { create(:google_data_feed, store: store, slug: 'google') }

  before { stub_store_preferences(store, storefront_url: 'https://shop.example.com') }

  context "with the default market's file in its default language" do
    let!(:feed_file) { create(:data_feed_file, :generated, data_feed: data_feed, market: market, locale: market.default_locale) }

    it 'serves it from storage, with no key, marked deprecated' do
      get '/api/v3/store/feeds/google.xml'

      expect(response).to have_http_status(:ok)
      expect(response.body).to include('<rss')
      expect(response.headers['Deprecation']).to match(/\A@\d+\z/)
      expect(response.headers['Link']).to include('rel="deprecation"')
      expect(response.headers['Cache-Control']).to include('private')
    end

    it 'never builds a file' do
      expect(Spree::DataFeeds::GooglePresenter).not_to receive(:new)

      get '/api/v3/store/feeds/google.xml'
    end
  end

  it 'answers 404 while no file is generated, such as with the storefront URL setting blank' do
    get '/api/v3/store/feeds/google.xml'

    expect(response).to have_http_status(:not_found)
    expect(response.headers['Deprecation']).to be_present
  end

  it 'answers 404 for an inactive feed' do
    data_feed.update!(active: false)
    create(:data_feed_file, :generated, data_feed: data_feed)

    get '/api/v3/store/feeds/google.xml'

    expect(response).to have_http_status(:not_found)
  end
end
