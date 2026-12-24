# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Admin Data Feeds API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  include_context 'API v3 Admin'

  let(:Authorization) { "Bearer #{admin_jwt_token}" }
  let(:'x-spree-api-key') { secret_api_key.plaintext_token }
  let!(:data_feed) { Spree::DataFeed::Google.create!(name: 'Google Shopping', active: true, store: store, slug: 'google-shopping') }
  let!(:feed_file) do
    Spree::DataFeedFile.create!(
      data_feed: data_feed, market: store.default_market, locale: store.default_market.default_locale, generated_at: Time.current, item_count: 1,
      file: { io: StringIO.new('<rss version="2.0"></rss>'), filename: 'feed.xml', content_type: 'application/xml', identify: false }
    )
  end

  before { stub_store_preferences(store, storefront_url: 'https://shop.example.com') }

  path '/api/v3/admin/data_feeds' do
    get 'List product feeds' do
      tags 'Product Feeds'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Returns the store's product feeds: its catalog as files a shopping service reads. Expand `files` for the
        address, state and item count of each file. A `google` feed has one file per market and language. An
        `openai` feed, which ChatGPT reads, has one file, for the market in `market_id`.
      DESC
      admin_scope :read, :settings
      admin_sdk_example 'data-feeds/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to expand: files.'
      pagination_parameters
      filter_parameters_for

      response '200', 'product feeds found' do
        let(:expand) { 'files' }

        schema SwaggerSchemaHelpers.paginated('DataFeed')

        run_test! do |response|
          row = JSON.parse(response.body)['data'].sole
          expect(row).to include('id' => data_feed.prefixed_id, 'type' => 'google', 'slug' => 'google-shopping', 'active' => true)
          expect(row['files'].sole).to include('market_id' => feed_file.market.prefixed_id, 'item_count' => 1)
        end
      end
    end

    post 'Create a product feed' do
      tags 'Product Feeds'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Creates a feed and generates its files in the background. A store has one feed of each type. Until the
        store's storefront URL is set, no file is written and each one reports `storefront_url_missing`.
      DESC
      admin_scope :write, :settings
      admin_sdk_example 'data-feeds/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '201', 'product feed created' do
        before { data_feed.destroy! }

        let(:body) { { type: 'google', name: 'Google free listings', slug: 'google-free' } }

        schema '$ref' => '#/components/schemas/DataFeed'

        run_test! do |response|
          expect(JSON.parse(response.body)).to include('type' => 'google', 'slug' => 'google-free', 'active' => true)
          expect(store.data_feeds.find_by(slug: 'google-free')).to be_a(Spree::DataFeed::Google)
        end
      end

      response '422', 'unknown type, or one the store already has a feed of' do
        let(:body) { { type: 'unknown', name: 'Google free listings' } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test! do |response|
          expect(JSON.parse(response.body).dig('error', 'code')).to eq('unknown_data_feed_type')
        end
      end
    end
  end

  path '/api/v3/admin/data_feeds/types' do
    get 'List product feed types' do
      tags 'Product Feeds'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Returns the feed types the store can create, including any an extension registers.'
      admin_scope :read, :settings
      admin_sdk_example 'data-feeds/types'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true

      response '200', 'product feed types found' do
        schema SwaggerSchemaHelpers.list(SwaggerSchemaHelpers.ref('DataFeedType'))

        run_test! do |response|
          expect(JSON.parse(response.body)['data']).to include(
            a_hash_including('type' => 'google', 'label' => 'Google Merchant Center', 'single_market' => false),
            a_hash_including('type' => 'openai', 'label' => 'ChatGPT', 'single_market' => true)
          )
        end
      end
    end
  end

  path '/api/v3/admin/data_feeds/{id}' do
    parameter name: :id, in: :path, type: :string, required: true

    get 'Get a product feed' do
      tags 'Product Feeds'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      admin_scope :read, :settings
      admin_sdk_example 'data-feeds/get'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to expand: files.'

      response '200', 'product feed found' do
        let(:id) { data_feed.prefixed_id }
        let(:expand) { 'files' }

        schema '$ref' => '#/components/schemas/DataFeed'

        run_test! do |response|
          market = feed_file.market
          expect(JSON.parse(response.body)['files'].sole).to include(
            'market_name' => market.name, 'locale' => market.default_locale, 'error_code' => nil,
            'storefront_url' => "https://shop.example.com/#{feed_file.country_code}/#{market.default_locale}/feeds/google-shopping.xml"
          )
        end
      end

      response '404', 'product feed not found' do
        let(:id) { 'df_missing' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end

    patch 'Update a product feed' do
      tags 'Product Feeds'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Setting `active` to false deletes the feed's files; setting it back to true generates them again.
        Changing `slug`, or the `market_id` of an `openai` feed, changes the address the shopping service must be
        given. The type cannot be changed.
      DESC
      admin_scope :write, :settings
      admin_sdk_example 'data-feeds/update'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '200', 'product feed updated' do
        let(:id) { data_feed.prefixed_id }
        let(:body) { { name: 'Google Ads', active: false } }

        schema '$ref' => '#/components/schemas/DataFeed'

        run_test! do |response|
          expect(JSON.parse(response.body)).to include('name' => 'Google Ads', 'active' => false)
          expect(data_feed.files.reload).to be_empty
        end
      end

      response '422', 'invalid params' do
        let(:id) { data_feed.prefixed_id }
        let(:body) { { name: '' } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end

    delete 'Delete a product feed' do
      tags 'Product Feeds'
      security [api_key: [], bearer_auth: []]
      description 'Deletes the feed and its files. Its addresses stop working at once.'
      admin_scope :write, :settings
      admin_sdk_example 'data-feeds/delete'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true

      response '204', 'product feed deleted' do
        let(:id) { data_feed.prefixed_id }

        run_test!
      end
    end
  end

  path '/api/v3/admin/data_feeds/{id}/regenerate' do
    parameter name: :id, in: :path, type: :string, required: true

    post 'Regenerate a product feed' do
      tags 'Product Feeds'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Generates the feed's files again in the background, without waiting for the next scheduled run. The
        current files are served until the new ones are ready; `generated_at` on each file says when it was made.
      DESC
      admin_scope :write, :settings
      admin_sdk_example 'data-feeds/regenerate'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true

      response '202', 'regeneration queued' do
        let(:id) { data_feed.prefixed_id }

        schema '$ref' => '#/components/schemas/DataFeed'

        run_test! do
          expect(Spree::DataFeeds::GenerateJob).to have_been_enqueued.with(data_feed.id).at_least(:once)
        end
      end

      response '422', 'the feed is turned off' do
        let(:id) { data_feed.tap { |feed| feed.update!(active: false) }.prefixed_id }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test! do |response|
          expect(JSON.parse(response.body).dig('error', 'code')).to eq('data_feed_inactive')
        end
      end

      response '503', 'the queue refused the job' do
        before { allow(Spree::DataFeeds::GenerateJob).to receive(:perform_later).and_return(false) }

        let(:id) { data_feed.prefixed_id }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end
end
