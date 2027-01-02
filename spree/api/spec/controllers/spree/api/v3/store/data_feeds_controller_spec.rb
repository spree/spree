# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::DataFeedsController, type: :controller do
  render_views

  include_context 'API v3 Store'

  let(:api_key) { create_api_key(name: 'Storefront server', key_type: 'publishable', server_side: true, store: store) }
  let(:market) { store.default_market }
  let(:data_feed) { Spree::DataFeed::Google.create!(name: 'test', active: true, store: store, slug: 'google') }
  let!(:feed_file) do
    Spree::DataFeedFile.create!(
      data_feed: data_feed, market: market, locale: market.default_locale, generated_at: Time.current, item_count: 1,
      file: { io: StringIO.new('<rss version="2.0"></rss>'), filename: 'feed.xml', content_type: 'application/xml', identify: false }
    )
  end

  before do
    stub_store_preferences(store, storefront_url: 'https://shop.example.com')
    request.headers['x-spree-api-key'] = api_key.token
  end

  describe 'GET #show' do
    def request_feed
      get :show, params: { slug: 'google', country: market.default_country.iso.downcase, locale: market.default_locale }
    end

    # The file carries every price, so it is no more public than they are.
    it 'refuses the file while prices are for company members only' do
      store.default_channel.update!(preferred_storefront_access: 'company_required')

      request_feed

      expect(response).to have_http_status(:unauthorized)
    end

    # A proxy that compresses the file turns a strong ETag into a weak one.
    it 'sends a weak ETag, which survives a proxy that compresses the file' do
      request_feed

      expect(response.headers['ETag']).to start_with('W/')
    end

    it 'sends a file larger than one chunk whole' do
      stub_const('Spree::Api::V3::Store::StreamsDataFeedFile::CHUNK_SIZE', 10)

      request_feed

      expect(response.body).to eq(feed_file.file.download.force_encoding(response.body.encoding))
    end

    it 'answers feed_not_ready, not half a file, when storage returns only part of it' do
      blob = feed_file.file.blob
      blob.service.upload(blob.key, StringIO.new(blob.download.first(20)))

      expect(Rails.error).to receive(:report).with(an_instance_of(ActiveStorage::IntegrityError), hash_including(source: 'spree.data_feeds'))

      request_feed

      expect(response).to have_http_status(:not_found)
      expect(json_response.dig('error', 'code')).to eq('feed_not_ready')
      expect(response.headers['ETag']).to be_nil
    end

    context 'when as many downloads run as the server allows' do
      let(:slots) { Concurrent::Semaphore.new(1) }

      before do
        stub_const('Spree::Api::V3::Store::StreamsDataFeedFile::DOWNLOAD_SLOTS', slots)
        stub_const('Spree::Api::V3::Store::StreamsDataFeedFile::DOWNLOAD_SLOT_WAIT', 0.01)
      end

      it 'asks the client to come back, without a validator for a file it did not send' do
        slots.acquire

        request_feed

        expect(response).to have_http_status(:too_many_requests)
        expect(json_response.dig('error', 'code')).to eq('rate_limit_exceeded')
        expect(response.headers['Retry-After']).to eq('30')
        expect(response.headers['ETag']).to be_nil
        expect(slots.available_permits).to eq(0)
      end

      it 'still answers a client whose copy is current' do
        request_feed
        slots.acquire
        request.headers['If-None-Match'] = response.headers['ETag']

        request_feed

        expect(response).to have_http_status(:not_modified)
      end

      it 'frees the place when a download ends or fails' do
        request_feed
        expect(slots.available_permits).to eq(1)

        feed_file.file.blob.service.delete(feed_file.file.blob.key)
        request_feed

        expect(response).to have_http_status(:not_found)
        expect(slots.available_permits).to eq(1)
      end
    end
  end
end
