# frozen_string_literal: true

require 'spec_helper'

# The keyless feed URL shipped since 5.4: deprecated, removed in 6.5.
RSpec.describe 'GET /api/v3/store/feeds/:slug.xml', type: :request do
  let(:store) { @default_store }
  let(:market) { store.default_market }
  let!(:data_feed) { Spree::DataFeed::Google.create!(name: 'test', active: true, store: store, slug: 'google') }

  def create_feed_file
    Spree::DataFeedFile.create!(
      data_feed: data_feed, market: market, locale: market.default_locale, generated_at: Time.current, item_count: 1,
      file: { io: StringIO.new('<rss version="2.0"></rss>'), filename: 'feed.xml', content_type: 'application/xml', identify: false }
    )
  end

  before { stub_store_preferences(store, storefront_url: 'https://shop.example.com') }

  context "with the default market's file in its default language" do
    let!(:feed_file) { create_feed_file }

    it 'serves it from storage, with no key, marked deprecated' do
      get '/api/v3/store/feeds/google.xml'

      expect(response).to have_http_status(:ok)
      expect(response.body).to include('<rss')
      expect(response.headers['Deprecation']).to match(/\A@\d+\z/)
      expect(response.headers['Link']).to include('rel="deprecation"')
      expect(response.headers['Cache-Control']).to include('private')
    end

    # Anyone can call this address, so its slow downloads must not refuse the
    # storefront's.
    it "limits its downloads apart from the storefront's, without waiting" do
      slots = Concurrent::Semaphore.new(0)
      stub_const('Spree::Api::V3::Store::FeedsController::KEYLESS_DOWNLOAD_SLOTS', slots)
      expect(slots).to receive(:try_acquire).with(1, 0).and_call_original

      get '/api/v3/store/feeds/google.xml'
      expect(response).to have_http_status(:too_many_requests)
      expect(response.headers['Retry-After']).to eq('30')

      key = create_api_key(name: 'Storefront server', key_type: 'publishable', server_side: true, store: store)
      get '/api/v3/store/data_feeds/google', params: { country: market.default_country.iso, locale: market.default_locale },
                                             headers: { 'x-spree-api-key' => key.token }
      expect(response).to have_http_status(:ok)
    end

    it 'never builds a file' do
      expect(Spree::DataFeeds::GooglePresenter).not_to receive(:new)

      get '/api/v3/store/feeds/google.xml'
    end
  end

  it 'does not serve a ChatGPT feed, which is newer than this address' do
    feed = create(:open_ai_data_feed, store: store, slug: 'openai', market: market)
    create(:data_feed_file, :generated, data_feed: feed, market: market, locale: market.default_locale)

    get '/api/v3/store/feeds/openai.xml'

    expect(response).to have_http_status(:not_found)
  end

  it 'answers 404 while no file is generated, such as with the storefront URL setting blank' do
    get '/api/v3/store/feeds/google.xml'

    expect(response).to have_http_status(:not_found)
    expect(response.headers['Deprecation']).to be_present
  end

  it 'answers 404 for an inactive feed' do
    data_feed.update!(active: false)
    create_feed_file

    get '/api/v3/store/feeds/google.xml'

    expect(response).to have_http_status(:not_found)
  end
end
