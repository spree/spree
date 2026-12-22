require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::DataFeedsController, type: :controller do
  render_views

  include_context 'API v3 Admin authenticated'

  let(:other_store) { create(:store) }
  let!(:other_feed) { create(:google_data_feed, store: other_store) }
  let!(:data_feed) { create(:google_data_feed, store: store, name: 'Google Shopping') }

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    subject { get :index, params: { expand: 'files' }, as: :json }

    before do
      create(:data_feed_file, data_feed: data_feed)
      create(:data_feed_file, data_feed: create(:google_data_feed, store: store, name: 'Google Ads'))
    end

    it_behaves_like 'a list without N+1 queries'

    it "lists only the store's feeds" do
      subject

      expect(json_response['data'].pluck('name')).to contain_exactly('Google Shopping', 'Google Ads')
    end

    it 'gives no address while the storefront URL is blank' do
      stub_store_preferences(store, storefront_url: nil)

      subject

      expect(json_response['data'].flat_map { |feed| feed['files'].pluck('storefront_url') }).to eq([nil, nil])
    end

    it 'filters by type' do
      get :index, params: { q: { type_eq: 'google' } }, as: :json

      expect(json_response['data'].size).to eq(2)
    end
  end

  describe 'POST #create' do
    it 'never takes the store or a class name from the request' do
      post :create, params: { type: 'google', name: 'Mine', store_id: other_store.prefixed_id }, as: :json

      expect(response).to have_http_status(:created)
      expect(store.data_feeds.pluck(:name)).to include('Mine')

      post :create, params: { type: 'Spree::DataFeed::Google', name: 'Theirs' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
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
