# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Admin Channels API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  use_record_fixtures

  include_context 'API v3 Admin'

  let(:Authorization) { "Bearer #{admin_jwt_token}" }
  let!(:channel) { Spree::Channel.create!(store: store, name: 'Wholesale', code: 'wholesale') }

  path '/api/v3/admin/channels' do
    get 'List channels' do
      tags 'Channels'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Returns the channels configured for the current store.'
      admin_scope :read, :settings
      admin_sdk_example 'channels/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :page, in: :query, type: :integer, required: false
      parameter name: :limit, in: :query, type: :integer, required: false
      filter_parameters_for

      response '200', 'channels found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        schema SwaggerSchemaHelpers.paginated('Channel')

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data'].pluck('id')).to include(channel.prefixed_id)
        end
      end
    end

    post 'Create a channel' do
      tags 'Channels'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Creates a new channel on the current store. `code` is normalized to a
        URL-safe slug (`Point of Sale` → `point-of-sale`); when omitted it's
        derived from `name`.
      DESC
      admin_scope :write, :settings
      admin_sdk_example 'channels/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '201', 'channel created' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { { name: 'Marketplace', code: 'marketplace' } }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['code']).to eq('marketplace')
        end
      end
    end
  end

  path '/api/v3/admin/channels/{id}' do
    parameter name: :id, in: :path, type: :string, required: true

    get 'Get a channel' do
      tags 'Channels'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      admin_scope :read, :settings
      admin_sdk_example 'channels/get'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true

      response '200', 'channel found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { channel.prefixed_id }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to eq(channel.prefixed_id)
        end
      end
    end

    patch 'Update a channel' do
      tags 'Channels'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      admin_scope :write, :settings
      admin_sdk_example 'channels/update'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '200', 'channel updated' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { channel.prefixed_id }
        let(:body) do
          { name: 'Wholesale (Updated)', storefront_access: 'login_required', guest_checkout: false }
        end

        run_test! do |response|
          channel.reload
          expect(channel.name).to eq('Wholesale (Updated)')
          expect(channel.preferred_storefront_access).to eq('login_required')
          expect(channel.preferred_guest_checkout).to be(false)
        end
      end
    end

    delete 'Delete a channel' do
      tags 'Channels'
      security [api_key: [], bearer_auth: []]
      admin_scope :write, :settings
      admin_sdk_example 'channels/delete'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true

      response '204', 'channel deleted' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { channel.prefixed_id }

        run_test! do |response|
          expect(Spree::Channel.find_by(id: channel.id)).to be_nil
        end
      end
    end
  end

  path '/api/v3/admin/channels/{id}/add_products' do
    parameter name: :id, in: :path, type: :string, required: true

    post 'Publish products on a channel' do
      tags 'Channels'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Publishes the listed products on this channel. Idempotent — re-publishing
        an already-published product updates its publication window. Products from
        sibling stores are silently dropped.
      DESC
      admin_scope :write, :products
      admin_sdk_example 'channels/add-products'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '200', 'products published' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { channel.prefixed_id }
        let(:product) do
          Spree::Product.create!(
            name: "Product #{SecureRandom.hex(3)}",
            sku: "PRODUCT-#{SecureRandom.hex(3)}",
            status: 'active',
            prices: [{ currency: 'USD', amount: 19.99 }]
          )
        end
        let(:body) { { product_ids: [product.prefixed_id] } }

        schema '$ref' => '#/components/schemas/BulkProductResult'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data).to eq('product_count' => 1)
          expect(channel.reload.products).to include(product)
        end
      end
    end
  end

  path '/api/v3/admin/channels/{id}/remove_products' do
    parameter name: :id, in: :path, type: :string, required: true

    post 'Unpublish products from a channel' do
      tags 'Channels'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Unpublishes the listed products from this channel.'
      admin_scope :write, :products
      admin_sdk_example 'channels/remove-products'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '200', 'products unpublished' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { channel.prefixed_id }
        let(:product) do
          Spree::Product.create!(
            name: "Product #{SecureRandom.hex(3)}",
            sku: "PRODUCT-#{SecureRandom.hex(3)}",
            status: 'active',
            prices: [{ currency: 'USD', amount: 19.99 }]
          )
        end
        let(:body) { { product_ids: [product.prefixed_id] } }

        before { channel.add_products([product.id]) }

        schema '$ref' => '#/components/schemas/BulkProductResult'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data).to eq('product_count' => 1)
          expect(channel.reload.products).not_to include(product)
        end
      end
    end
  end

  path '/api/v3/admin/channels/{id}/add_categories' do
    parameter name: :id, in: :path, type: :string, required: true

    post 'Publish categories on a channel' do
      tags 'Channels'
      admin_operation :write, :settings, description: <<~DESC
        Publishes the listed categories on this channel, in one request. Use it to fill a channel
        that was added after the categories were created, or to schedule many at once: `published_at`
        and `unpublished_at` set the window on every one. Publishing again keeps an existing window
        unless a new one is given. Categories from other stores are ignored.
      DESC
      admin_sdk_example 'channels/add-categories'
      request_body_for

      response '200', 'categories published' do
        let(:id) { channel.prefixed_id }
        let(:category) { Spree::Category.create!(name: "Category #{SecureRandom.hex(3)}", store: store) }
        let(:body) { { category_ids: [category.prefixed_id] } }

        schema '$ref' => '#/components/schemas/BulkPublicationResult'

        run_test! do |response|
          expect(JSON.parse(response.body)).to eq('count' => 1)
          expect(channel.reload.categories).to include(category)
        end
      end
    end
  end

  path '/api/v3/admin/channels/{id}/remove_categories' do
    parameter name: :id, in: :path, type: :string, required: true

    post 'Unpublish categories from a channel' do
      tags 'Channels'
      admin_operation :write, :settings, description: <<~DESC
        Takes the listed categories off this channel, in one request. Shoppers on the channel stop
        seeing them straight away, and their subcategories with them. Categories not published there are ignored.
      DESC
      admin_sdk_example 'channels/remove-categories'
      request_body_for

      response '200', 'categories unpublished' do
        let(:id) { channel.prefixed_id }
        let(:category) { Spree::Category.create!(name: "Category #{SecureRandom.hex(3)}", store: store) }
        let(:body) { { category_ids: [category.prefixed_id] } }

        before { channel.publish_records(Spree::Category, [category.id]) }

        schema '$ref' => '#/components/schemas/BulkPublicationResult'

        run_test! do |response|
          expect(JSON.parse(response.body)).to eq('count' => 1)
          expect(channel.reload.categories).not_to include(category)
        end
      end
    end
  end

  path '/api/v3/admin/channels/{id}/add_collections' do
    parameter name: :id, in: :path, type: :string, required: true

    post 'Publish collections on a channel' do
      tags 'Channels'
      admin_operation :write, :settings, description: <<~DESC
        Publishes the listed collections on this channel, in one request. Use it to fill a channel
        that was added after the collections were created, or to schedule many at once: `published_at`
        and `unpublished_at` set the window on every one. Publishing again keeps an existing window
        unless a new one is given. Collections from other stores are ignored.
      DESC
      admin_sdk_example 'channels/add-collections'
      request_body_for

      response '200', 'collections published' do
        let(:id) { channel.prefixed_id }
        let(:collection) { Spree::Collection.create!(name: "Collection #{SecureRandom.hex(3)}", store: store) }
        let(:body) { { collection_ids: [collection.prefixed_id] } }

        schema '$ref' => '#/components/schemas/BulkPublicationResult'

        run_test! do |response|
          expect(JSON.parse(response.body)).to eq('count' => 1)
          expect(channel.reload.collections).to include(collection)
        end
      end
    end
  end

  path '/api/v3/admin/channels/{id}/remove_collections' do
    parameter name: :id, in: :path, type: :string, required: true

    post 'Unpublish collections from a channel' do
      tags 'Channels'
      admin_operation :write, :settings, description: <<~DESC
        Takes the listed collections off this channel, in one request. Shoppers on the channel stop
        seeing them straight away. Collections not published there are ignored.
      DESC
      admin_sdk_example 'channels/remove-collections'
      request_body_for

      response '200', 'collections unpublished' do
        let(:id) { channel.prefixed_id }
        let(:collection) { Spree::Collection.create!(name: "Collection #{SecureRandom.hex(3)}", store: store) }
        let(:body) { { collection_ids: [collection.prefixed_id] } }

        before { channel.publish_records(Spree::Collection, [collection.id]) }

        schema '$ref' => '#/components/schemas/BulkPublicationResult'

        run_test! do |response|
          expect(JSON.parse(response.body)).to eq('count' => 1)
          expect(channel.reload.collections).not_to include(collection)
        end
      end
    end
  end
end
