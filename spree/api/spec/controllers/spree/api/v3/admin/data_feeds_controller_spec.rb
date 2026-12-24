require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::DataFeedsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let(:other_store) { spree_stores(:other) }
  let!(:other_feed) { Spree::DataFeed::Google.create!(name: 'test', active: true, store: other_store) }
  let!(:data_feed) { Spree::DataFeed::Google.create!(name: 'Google Shopping', active: true, store: store) }

  before { request.headers.merge!(headers) }

  def create_feed_file(feed)
    feed.files.create!(market: store.default_market, locale: store.default_market.default_locale)
  end

  describe 'GET #index' do
    subject { get :index, params: { expand: 'files' }, as: :json }

    let(:custom_feed) { CustomDataFeed.create!(store: store, name: 'Custom') }

    before do
      stub_const('CustomDataFeed', Class.new(Spree::DataFeed) { def self.provider_name = 'custom' })
      create_feed_file(data_feed)
      create_feed_file(custom_feed)
    end

    it_behaves_like 'a list without N+1 queries'

    it "lists only the store's feeds" do
      subject

      expect(json_response['data'].pluck('name')).to contain_exactly('Google Shopping', 'Custom')
    end

    it 'gives no address while the storefront URL is blank' do
      stub_store_preferences(store, storefront_url: nil)

      subject

      expect(json_response['data'].flat_map { |feed| feed['files'].pluck('storefront_url') }).to eq([nil, nil])
    end

    it 'filters by type' do
      get :index, params: { q: { type_eq: 'google' } }, as: :json

      expect(json_response['data'].pluck('name')).to eq(['Google Shopping'])
    end
  end

  describe 'POST #create' do
    it 'refuses a second feed of a type' do
      post :create, params: { type: 'google', name: 'Google Ads' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response.dig('error', 'details')).to have_key('type')
    end

    it 'never takes the store or a class name from the request' do
      data_feed.destroy!
      post :create, params: { type: 'google', name: 'Mine', store_id: other_store.prefixed_id }, as: :json

      expect(response).to have_http_status(:created)
      expect(store.data_feeds.pluck(:name)).to include('Mine')

      post :create, params: { type: 'Spree::DataFeed::Google', name: 'Theirs' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe 'the market of an openai feed' do
    let!(:canada) { create_market(store: store, name: 'Canada', currency: 'CAD', countries: [Spree::Country.by_iso('CA')]) }

    it 'is chosen by the request' do
      post :create, params: { type: 'openai', name: 'ChatGPT', market_id: canada.prefixed_id }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response).to include('type' => 'openai', 'market_id' => canada.prefixed_id)
    end

    it 'can be changed, but never to a market of another store' do
      feed = Spree::DataFeed::OpenAi.create!(name: 'ChatGPT', active: true, store: store)

      patch :update, params: { id: feed.prefixed_id, market_id: canada.prefixed_id }, as: :json
      expect(json_response).to include('market_id' => canada.prefixed_id)

      patch :update, params: { id: feed.prefixed_id, market_id: other_store.default_market.prefixed_id }, as: :json
      expect(response).not_to be_successful
      expect(feed.reload.market).to eq(canada)
    end

    it 'is refused on a google feed, which covers every market' do
      patch :update, params: { id: data_feed.prefixed_id, market_id: canada.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response.dig('error', 'details')).to have_key('market')
    end
  end

  describe 'PATCH #update' do
    it 'keeps the type' do
      patch :update, params: { id: data_feed.prefixed_id, type: 'other', name: 'Renamed' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).to include('type' => 'google', 'name' => 'Renamed')
    end
  end

  describe 'POST #regenerate' do
    it "does not reach another store's feed" do
      post :regenerate, params: { id: other_feed.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end

    it 'says so when the queue refuses the job' do
      allow(Spree::DataFeeds::GenerateJob).to receive(:perform_later).and_return(false)

      post :regenerate, params: { id: data_feed.prefixed_id }, as: :json

      expect(response).to have_http_status(:service_unavailable)
      expect(json_response.dig('error', 'code')).to eq('data_feed_not_queued')
    end
  end
end
