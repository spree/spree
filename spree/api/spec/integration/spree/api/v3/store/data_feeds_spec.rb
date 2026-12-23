# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Product Feeds API', type: :request, swagger_doc: 'api-reference/store.yaml' do
  include_context 'API v3 Store'

  let(:api_key) { create(:api_key, :publishable, :server_side, store: store) }
  let(:market) { store.default_market }
  let(:data_feed) { create(:google_data_feed, store: store, slug: 'google') }
  let!(:feed_file) { create(:data_feed_file, :generated, data_feed: data_feed, market: market, locale: market.default_locale) }

  let(:slug) { 'google' }
  let(:country) { market.default_country.iso.downcase }
  let(:locale) { market.default_locale }
  let(:'x-spree-api-key') { api_key.token }

  before { stub_store_preferences(store, storefront_url: 'https://shop.example.com') }

  path '/api/v3/store/data_feeds/{slug}' do
    parameter name: :slug, in: :path, type: :string, required: true, description: "The feed's slug"

    get 'Get a product feed file' do
      tags 'Product Feeds'
      produces 'application/xml'
      security [api_key: []]
      description <<~DESC
        Streams the stored file of a product feed for one market and language, as the storefront
        serves it at `/{country}/{locale}/feeds/{slug}.xml`. Feeds are generated in the background;
        this endpoint never builds one. Only a server-side publishable key may read a feed: any other
        key gets `403`. The country and locale must match one of the feed's files exactly, with no
        fallback to the default market or language. Feeds list what the store's default channel sells,
        whatever channel the key is bound to. Revalidate with `If-None-Match` or `If-Modified-Since`.
      DESC

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :country, in: :query, type: :string, required: true,
                description: 'A country of the market, as an ISO 3166-1 alpha-2 code'
      parameter name: :locale, in: :query, type: :string, required: true, description: 'A language the market supports'

      response '200', 'the feed file' do
        schema type: :string

        run_test! do |response|
          expect(response.body).to include('<rss')
          expect(response.media_type).to eq('application/xml')
          expect(response.headers['ETag']).to be_present
          expect(response.headers['Last-Modified']).to eq(feed_file.file.blob.created_at.httpdate)
          expect(response.headers['Cache-Control']).to include('private')
          expect(response.headers['Cache-Control']).not_to include('public')
          expect(response.headers['Location']).to be_nil
          expect(response.headers['X-Content-Type-Options']).to eq('nosniff')
        end
      end

      response '403', 'a key that is not server-side' do
        let(:api_key) { create(:api_key, :publishable, store: store) }

        # Errors are JSON, whatever the success response is.
        metadata[:response][:content] = { 'application/json' => { schema: { '$ref' => '#/components/schemas/ErrorResponse' } } }

        run_test! do |response|
          expect(JSON.parse(response.body).dig('error', 'code')).to eq('access_denied')
        end
      end

      response '404', 'a country the store does not sell in' do
        let(:country) { 'jp' }

        metadata[:response][:content] = { 'application/json' => { schema: { '$ref' => '#/components/schemas/ErrorResponse' } } }

        run_test! do |response|
          expect(JSON.parse(response.body).dig('error', 'code')).to eq('record_not_found')
        end
      end

      response '404', 'a language the market does not support' do
        let(:locale) { 'xx' }

        metadata[:response][:content] = { 'application/json' => { schema: { '$ref' => '#/components/schemas/ErrorResponse' } } }

        run_test! do |response|
          expect(JSON.parse(response.body).dig('error', 'code')).to eq('record_not_found')
        end
      end

      response '404', 'a market and language with no file yet' do
        before { feed_file.destroy! }

        metadata[:response][:content] = { 'application/json' => { schema: { '$ref' => '#/components/schemas/ErrorResponse' } } }

        run_test! do |response|
          expect(JSON.parse(response.body).dig('error', 'code')).to eq('feed_not_ready')
        end
      end

      response '404', 'an inactive feed' do
        before { data_feed.update!(active: false) }

        metadata[:response][:content] = { 'application/json' => { schema: { '$ref' => '#/components/schemas/ErrorResponse' } } }

        run_test! do |response|
          expect(JSON.parse(response.body).dig('error', 'code')).to eq('record_not_found')
        end
      end
    end
  end

  describe 'serving' do
    let(:headers) { { 'x-spree-api-key' => api_key.token } }

    def get_feed(params = { country: country, locale: locale }, extra_headers = {})
      get "/api/v3/store/data_feeds/#{slug}", params: params, headers: headers.merge(extra_headers)
    end

    it 'answers 304 when the stored file has not changed' do
      get_feed
      etag = response.headers['ETag']

      get_feed({ country: country, locale: locale }, 'If-None-Match' => etag)

      expect(response).to have_http_status(:not_modified)
    end

    # A proxy that compresses the file turns a strong ETag into a weak one.
    it 'sends a weak ETag, which survives a proxy that compresses the file' do
      get_feed

      expect(response.headers['ETag']).to start_with('W/')
    end

    it 'sends a file larger than one chunk whole' do
      stub_const('Spree::Api::V3::Store::StreamsDataFeedFile::CHUNK_SIZE', 10)

      get_feed

      expect(response.body).to eq(feed_file.file.download.force_encoding(response.body.encoding))
    end

    it 'answers feed_not_ready, not half a file, when storage returns only part of it' do
      blob = feed_file.file.blob
      blob.service.upload(blob.key, StringIO.new(blob.download.first(20)))

      expect(Rails.error).to receive(:report).with(an_instance_of(ActiveStorage::IntegrityError), hash_including(source: 'spree.data_feeds'))

      get_feed

      expect(response).to have_http_status(:not_found)
      expect(JSON.parse(response.body).dig('error', 'code')).to eq('feed_not_ready')
      expect(response.headers['ETag']).to be_nil
    end

    it 'takes the country and locale from the headers too, and varies on them' do
      get_feed({}, 'x-spree-country' => country.upcase, 'x-spree-locale' => locale)

      expect(response).to have_http_status(:ok)
      expect(response.headers['Vary']).to include('X-Spree-Country', 'X-Spree-Locale')
    end

    it 'answers feed_not_ready, not an empty file, when the stored bytes are missing' do
      blob = feed_file.file.blob
      blob.service.delete(blob.key)

      get_feed

      expect(response).to have_http_status(:not_found)
      expect(JSON.parse(response.body).dig('error', 'code')).to eq('feed_not_ready')
      expect(response.headers['ETag']).to be_nil
    end

    it "never falls back to the default market's file for a country the store does not sell in" do
      get_feed(country: 'jp', locale: locale)

      expect(response).to have_http_status(:not_found)
    end

    it "serves the file of the country's market" do
      europe = create(:market, store: store, name: 'Europe', currency: 'EUR', countries: [Spree::Country.by_iso('DE')],
                               default_locale: 'de', supported_locales: %w[de fr])
      create(:data_feed_file, data_feed: data_feed, market: europe, locale: 'fr').tap do |europe_file|
        europe_file.file.attach(io: StringIO.new('<rss>europe</rss>'), filename: 'europe.xml', content_type: 'application/xml', identify: false)
      end

      get_feed(country: 'de', locale: 'fr')

      expect(response.body).to eq('<rss>europe</rss>')
    end

    it "is another store's feed only with that store's key" do
      other_feed = create(:google_data_feed, store: create(:store), slug: 'other')
      create(:data_feed_file, :generated, data_feed: other_feed)

      get '/api/v3/store/data_feeds/other', params: { country: country, locale: locale }, headers: headers

      expect(response).to have_http_status(:not_found)
    end

    it "applies the default channel's login gate, whichever channel the key is bound to" do
      store.default_channel.update!(preferred_storefront_access: 'login_required')
      open_channel = create(:channel, store: store)
      bound_key = create(:api_key, :publishable, :server_side, store: store, channel: open_channel)

      get "/api/v3/store/data_feeds/#{slug}", params: { country: country, locale: locale }, headers: { 'x-spree-api-key' => bound_key.token }

      expect(response).to have_http_status(:unauthorized)
    end

    it 'serves an open default channel with a key bound to a channel that requires a login' do
      gated_channel = create(:channel, store: store, preferred_storefront_access: 'login_required')
      bound_key = create(:api_key, :publishable, :server_side, store: store, channel: gated_channel)

      get "/api/v3/store/data_feeds/#{slug}", params: { country: country, locale: locale }, headers: { 'x-spree-api-key' => bound_key.token }

      expect(response).to have_http_status(:ok)
    end

    it "serves a custom feed type's files" do
      stub_const('CustomDataFeed', Class.new(Spree::DataFeed))
      data_feed.update_columns(type: 'CustomDataFeed')

      get_feed

      expect(response).to have_http_status(:ok)
    end

    it 'serves nothing when the default channel hides prices from guests' do
      store.default_channel.update!(preferred_storefront_access: 'prices_hidden')

      get_feed

      expect(response).to have_http_status(:unauthorized)
    end

    it 'serves nothing once the storefront URL setting is cleared, whose address every link starts with' do
      stub_store_preferences(store, storefront_url: nil)

      get_feed

      expect(response).to have_http_status(:not_found)
      expect(JSON.parse(response.body).dig('error', 'code')).to eq('feed_not_ready')
    end

    it 'refuses a secret key' do
      secret_key = create(:api_key, :secret, store: store)

      get "/api/v3/store/data_feeds/#{slug}", params: { country: country, locale: locale }, headers: { 'x-spree-api-key' => secret_key.token }

      expect(response.status).to be_in([401, 403])
    end
  end
end
