# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Admin Collections API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  use_record_fixtures

  include_context 'API v3 Admin'

  let!(:collection) { Spree::Collection.create!(store: store, name: 'Summer Sale', channels: [store.default_channel]) }
  let(:Authorization) { "Bearer #{admin_jwt_token}" }

  path '/api/v3/admin/collections' do
    get 'List collections' do
      tags 'Collections'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Returns a paginated list of the store\'s collections.'
      admin_scope :read, :collections

      admin_sdk_example 'collections/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :page, in: :query, type: :integer, required: false, description: 'Page number'
      parameter name: :limit, in: :query, type: :integer, required: false, description: 'Number of records per page'
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to expand (e.g., rules, custom_fields, translations).'
      filter_parameters_for

      response '200', 'collections found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        schema SwaggerSchemaHelpers.paginated('Collection')

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data']).to be_an(Array)
        end
      end
    end

    post 'Create a collection' do
      tags 'Collections'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Creates a manual or automatic (rule-based) collection. For automatic collections, send the full desired rule set under `rules`.'
      admin_scope :write, :collections

      admin_sdk_example 'collections/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      request_body_for

      response '201', 'collection created' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) do
          {
            name: 'On Sale',
            automatic: true,
            rules_match_policy: 'any',
            rules: [{ type: 'tag', value: 'summer', match_policy: 'contains' }]
          }
        end

        schema '$ref' => '#/components/schemas/Collection'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['name']).to eq('On Sale')
          # `rules` is expand-gated, so the create echo mirrors a read: pass
          # `?expand=rules` to see the persisted set back.
          expect(data).not_to have_key('rules')
        end
      end

      response '422', 'validation error' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { { name: '' } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/admin/collections/{id}' do
    get 'Get a collection' do
      tags 'Collections'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Returns a single collection by ID, including its rules.'
      admin_scope :read, :collections

      admin_sdk_example 'collections/get'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Collection ID'
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to expand (e.g., rules, custom_fields, translations).'

      response '200', 'collection found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { collection.prefixed_id }

        schema '$ref' => '#/components/schemas/Collection'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to eq(collection.prefixed_id)
        end
      end

      response '404', 'collection not found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { 'coll_nonexistent' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end

    patch 'Update a collection' do
      tags 'Collections'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Updates a collection. Send `position` to reorder it within the flat list; send the full `rules` set to sync automatic rules.'
      admin_scope :write, :collections

      admin_sdk_example 'collections/update'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Collection ID'
      request_body_for

      response '200', 'collection updated' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { collection.prefixed_id }
        let(:body) { { name: 'Winter Sale' } }

        schema '$ref' => '#/components/schemas/Collection'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['name']).to eq('Winter Sale')
        end
      end
    end

    delete 'Delete a collection' do
      tags 'Collections'
      security [api_key: [], bearer_auth: []]
      description 'Deletes a collection.'
      admin_scope :write, :collections

      admin_sdk_example 'collections/delete'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Collection ID'

      response '204', 'collection deleted' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { collection.prefixed_id }

        run_test!
      end
    end
  end

  path '/api/v3/admin/collections/{collection_id}/products' do
    get 'List collection products' do
      tags 'Collections'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Products curated in the collection, ordered by their membership position.'
      admin_scope :read, :collections

      admin_sdk_example 'collection-products/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :collection_id, in: :path, type: :string, required: true, description: 'Collection ID'
      filter_parameters_for

      response '200', 'products found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:collection_id) { collection.prefixed_id }

        schema SwaggerSchemaHelpers.paginated('CollectionProduct')

        run_test!
      end
    end

    post 'Add products to a collection' do
      tags 'Collections'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Curates products into the collection in bulk (appended to the end). ' \
                  'Already-curated products are skipped; the count reports what was added.'
      admin_scope :write, :collections

      admin_sdk_example 'collection-products/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :collection_id, in: :path, type: :string, required: true, description: 'Collection ID'
      request_body_for

      response '201', 'products added' do
        let!(:product) do
          Spree::Product.create!(
            name: "Product #{SecureRandom.hex(3)}",
            sku: "PRODUCT-#{SecureRandom.hex(3)}",
            status: 'active',
            prices: [{ currency: 'USD', amount: 19.99 }],
            store: store
          )
        end
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:collection_id) { collection.prefixed_id }
        let(:body) { { product_ids: [product.prefixed_id] } }

        schema '$ref' => '#/components/schemas/ProductMembershipResult'

        run_test! do |response|
          expect(JSON.parse(response.body)['added_count']).to eq(1)
        end
      end
    end

    delete 'Remove products from a collection' do
      tags 'Collections'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Removes products from the collection\'s manual curation in bulk. ' \
                  'Ids that are not curated are ignored; the count reports what was removed.'
      admin_scope :write, :collections

      admin_sdk_example 'collection-products/delete'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :collection_id, in: :path, type: :string, required: true, description: 'Collection ID'
      request_body_for

      response '200', 'products removed' do
        let!(:product) do
          Spree::Product.create!(
            name: "Product #{SecureRandom.hex(3)}",
            sku: "PRODUCT-#{SecureRandom.hex(3)}",
            status: 'active',
            prices: [{ currency: 'USD', amount: 19.99 }],
            store: store
          )
        end
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:collection_id) { collection.prefixed_id }
        let(:body) { { product_ids: [product.prefixed_id] } }

        before { Spree::ProductCollection.create!(collection: collection, product: product, position: 1, source: 'manual') }

        schema '$ref' => '#/components/schemas/ProductMembershipResult'

        run_test! do |response|
          expect(JSON.parse(response.body)['removed_count']).to eq(1)
        end
      end
    end
  end

  path '/api/v3/admin/collections/{collection_id}/products/{id}/reposition' do
    patch 'Reposition a collection product' do
      tags 'Collections'
      operationId 'collections_reposition_product'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Moves a product to a new index among the collection\'s products.'
      admin_scope :write, :collections

      admin_sdk_example 'collection-products/reposition'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :collection_id, in: :path, type: :string, required: true, description: 'Collection ID'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Product ID'
      request_body_for

      response '204', 'product repositioned' do
        let!(:product) do
          Spree::Product.create!(
            name: "Product #{SecureRandom.hex(3)}",
            sku: "PRODUCT-#{SecureRandom.hex(3)}",
            status: 'active',
            prices: [{ currency: 'USD', amount: 19.99 }],
            store: store
          )
        end
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:collection_id) { collection.prefixed_id }
        let(:id) { product.prefixed_id }
        let(:body) { { new_position: 0 } }

        before { Spree::ProductCollection.create!(collection: collection, product: product, position: 1, source: 'manual') }

        run_test!
      end
    end
  end

  path '/api/v3/admin/collection_rules/types' do
    get 'List available collection rule types' do
      tags 'Collections'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Enumerates the registered rule kinds with their labels and descriptions — drives the rule picker on an automatic collection. Plugins extend the list by registering `Spree::CollectionRule` subclasses via `config.spree.collection_rules`. The `type` returned here is the wire shorthand accepted when writing a collection\'s `rules`.'
      admin_scope :read, :collections

      admin_sdk_example 'collection-rules/types'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true

      response '200', 'types found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        schema SwaggerSchemaHelpers.list(SwaggerSchemaHelpers.ref('CollectionRuleTypeDefinition'))

        run_test! do |response|
          data = JSON.parse(response.body)['data']
          expect(data.pluck('type')).to include('tag', 'sale', 'available_on', 'category', 'price', 'in_stock')
          expect(data.first).to include('label', 'description', 'schema', 'match_policies', 'value_required')
        end
      end
    end
  end

  path '/api/v3/admin/collections/{collection_id}/publications' do
    get 'List collection publications' do
      tags 'Collections'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Lists the sales channels a collection is published on, each with its optional publishing window. ' \
                  'A collection appears on a channel\'s storefront only while a publication exists and its window is open.'
      admin_scope :read, :collections

      admin_sdk_example 'collections/publications/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :collection_id, in: :path, type: :string, required: true, description: 'Collection ID'

      response '200', 'publications found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:collection_id) { collection.prefixed_id }

        schema SwaggerSchemaHelpers.paginated('CollectionPublication')

        run_test! do |response|
          channel_ids = JSON.parse(response.body)['data'].pluck('channel_id')
          expect(channel_ids).to include(store.default_channel.prefixed_id)
        end
      end

      response '404', 'collection not found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:collection_id) { 'coll_missing' }

        schema SwaggerSchemaHelpers.ref('ErrorResponse')

        run_test!
      end
    end

    post 'Publish a collection on a channel' do
      tags 'Collections'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Publishes a collection on a sales channel so shoppers on that channel can see it. ' \
                  'Set `published_at` to schedule the launch and `unpublished_at` to take it down later; both are optional.'
      admin_scope :write, :collections

      admin_sdk_example 'collections/publications/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :collection_id, in: :path, type: :string, required: true, description: 'Collection ID'
      request_body_for

      let(:unpublished) { Spree::Collection.create!(name: 'Winter Sale', store: store) }

      response '201', 'collection published' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:collection_id) { unpublished.prefixed_id }
        let(:body) { { channel_id: store.default_channel.prefixed_id, published_at: '2030-01-01T09:00:00Z' } }

        schema SwaggerSchemaHelpers.ref('CollectionPublication')

        run_test! do |response|
          expect(JSON.parse(response.body)).to include('channel_id' => store.default_channel.prefixed_id)
        end
      end

      response '422', 'already published on the channel' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:collection_id) { collection.prefixed_id }
        let(:body) { { channel_id: store.default_channel.prefixed_id } }

        schema SwaggerSchemaHelpers.ref('ErrorResponse')

        run_test!
      end
    end
  end

  path '/api/v3/admin/collections/{collection_id}/publications/{id}' do
    patch 'Update a collection publication' do
      tags 'Collections'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Changes when a collection goes live on a channel, or when it comes down. The channel itself cannot be changed.'
      admin_scope :write, :collections

      admin_sdk_example 'collections/publications/update'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :collection_id, in: :path, type: :string, required: true, description: 'Collection ID'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Collection publication ID'
      request_body_for

      response '200', 'publication updated' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:collection_id) { collection.prefixed_id }
        let(:id) { collection.publications.first.prefixed_id }
        let(:body) { { unpublished_at: '2030-02-01T09:00:00Z' } }

        schema SwaggerSchemaHelpers.ref('CollectionPublication')

        run_test! do |response|
          expect(JSON.parse(response.body)['unpublished_at']).to be_present
        end
      end
    end

    delete 'Unpublish a collection from a channel' do
      tags 'Collections'
      security [api_key: [], bearer_auth: []]
      description 'Takes a collection off a sales channel. Shoppers on that channel stop seeing it straight away.'
      admin_scope :write, :collections

      admin_sdk_example 'collections/publications/delete'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :collection_id, in: :path, type: :string, required: true, description: 'Collection ID'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Collection publication ID'

      response '204', 'collection unpublished' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:collection_id) { collection.prefixed_id }
        let(:id) { collection.publications.first.prefixed_id }

        run_test!
      end
    end
  end

  path '/api/v3/admin/collections/{collection_id}/exclusions' do
    get 'List collection exclusions' do
      tags 'Collections'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Lists the products kept out of a collection, whatever its rules match or a merchant picked.'
      admin_scope :read, :collections

      admin_sdk_example 'collections/exclusions/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :collection_id, in: :path, type: :string, required: true, description: 'Collection ID'
      parameter name: :expand, in: :query, type: :string, required: false, description: 'Pass `product` to embed each excluded product.'

      response '200', 'exclusions found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:collection_id) { collection.prefixed_id }

        before { Spree::CollectionExclusion.create!(product: spree_products(:shirt), collection: collection) }

        schema SwaggerSchemaHelpers.paginated('CollectionExclusion')

        run_test! do |response|
          expect(JSON.parse(response.body)['data'].size).to eq(1)
        end
      end
    end

    post 'Exclude a product from a collection' do
      tags 'Collections'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Keeps a product out of a collection even when the collection rules match it, and removes it if it is already in. ' \
                  'Adding the product to the collection by hand later lifts the exclusion.'
      admin_scope :write, :collections

      admin_sdk_example 'collections/exclusions/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :collection_id, in: :path, type: :string, required: true, description: 'Collection ID'
      request_body_for

      let(:product) do
        Spree::Product.create!(
          name: "Product #{SecureRandom.hex(3)}",
          sku: "PRODUCT-#{SecureRandom.hex(3)}",
          status: 'active',
          prices: [{ currency: 'USD', amount: 19.99 }],
          store: store
        )
      end

      response '201', 'product excluded' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:collection_id) { collection.prefixed_id }
        let(:body) { { product_id: product.prefixed_id } }

        schema SwaggerSchemaHelpers.ref('CollectionExclusion')

        run_test! do |response|
          expect(JSON.parse(response.body)['product_id']).to eq(product.prefixed_id)
        end
      end

      response '422', 'product already excluded' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:collection_id) { collection.prefixed_id }
        let(:body) { { product_id: product.prefixed_id } }

        before { Spree::CollectionExclusion.create!(collection: collection, product: product) }

        schema SwaggerSchemaHelpers.ref('ErrorResponse')

        run_test!
      end
    end
  end

  path '/api/v3/admin/collections/{collection_id}/exclusions/{id}' do
    delete 'Lift a collection exclusion' do
      tags 'Collections'
      security [api_key: [], bearer_auth: []]
      description 'Lets an excluded product back into a collection. The collection is regenerated, so the product returns if its rules still match.'
      admin_scope :write, :collections

      admin_sdk_example 'collections/exclusions/delete'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :collection_id, in: :path, type: :string, required: true, description: 'Collection ID'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Collection exclusion ID'

      response '204', 'exclusion lifted' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:collection_id) { collection.prefixed_id }
        let(:id) { Spree::CollectionExclusion.create!(product: spree_products(:cap), collection: collection).prefixed_id }

        run_test!
      end
    end
  end
end
