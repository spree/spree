# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Admin Products API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  use_record_fixtures

  include_context 'API v3 Admin'

  let!(:product) { spree_products(:shirt) }
  let(:Authorization) { "Bearer #{admin_jwt_token}" }

  path '/api/v3/admin/products' do
    get 'List products' do
      tags 'Products'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Returns a paginated list of products for the current store.'
      admin_scope :read, :products

      admin_sdk_example 'products/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :page, in: :query, type: :integer, required: false, description: 'Page number'
      parameter name: :limit, in: :query, type: :integer, required: false, description: 'Number of records per page'
      parameter name: :sort, in: :query, type: :string, required: false,
                description: 'Sort field (e.g., name, -name, price, -price, best_selling)'
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to expand (e.g., variants, media, option_types, categories). Use dot notation for nested expand (max 4 levels).'
      parameter name: :fields, in: :query, type: :string, required: false,
                description: 'Comma-separated list of fields to include (e.g., name,slug,price,status). id is always included.'
      filter_parameters_for

      response '200', 'products found' do
        before { Spree::Product.where.not(id: product.id).delete_all }

        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        schema SwaggerSchemaHelpers.paginated('Product')

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data']).to be_an(Array)
          expect(data['meta']).to include('page', 'limit', 'count', 'pages')
        end
      end

      response '401', 'unauthorized' do
        let(:'x-spree-api-key') { 'invalid' }
        let(:Authorization) { 'Bearer invalid' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end

    post 'Create a product' do
      tags 'Products'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Creates a new product. Supports nested variants with prices and option types.

        Option types and values are auto-created if they don't exist.
        Prices are upserted by currency. Stock items are upserted by stock location.
      DESC
      admin_scope :write, :products

      admin_sdk_example 'products/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      request_body_for

      response '201', 'product created' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { { name: 'New Product' } }

        schema '$ref' => '#/components/schemas/Product'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['name']).to eq('New Product')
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

  path '/api/v3/admin/products/{id}' do
    get 'Get a product' do
      tags 'Products'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Returns a single product by ID.'
      admin_scope :read, :products

      admin_sdk_example 'products/get'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Product ID (e.g., prod_xxx)'
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to expand (e.g., variants, media, option_types, categories). Use dot notation for nested expand (max 4 levels).'
      parameter name: :fields, in: :query, type: :string, required: false,
                description: 'Comma-separated list of fields to include (e.g., name,slug,price,status). id is always included.'

      response '200', 'product found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { product.prefixed_id }

        schema '$ref' => '#/components/schemas/Product'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to eq(product.prefixed_id)
        end
      end

      response '404', 'product not found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { 'prod_nonexistent' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end

    patch 'Update a product' do
      tags 'Products'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Updates a product. Only provided fields are updated.'
      admin_scope :write, :products

      admin_sdk_example 'products/update'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Product ID'
      request_body_for

      response '200', 'product updated' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { product.prefixed_id }
        let(:body) { { name: 'Updated Name' } }

        schema '$ref' => '#/components/schemas/Product'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['name']).to eq('Updated Name')
        end
      end

      response '422', 'validation error' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { product.prefixed_id }
        let(:body) { { name: '' } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end

    delete 'Delete a product' do
      tags 'Products'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Soft-deletes a product.'
      admin_scope :write, :products

      admin_sdk_example 'products/delete'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Product ID'

      response '204', 'product deleted' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { product.prefixed_id }

        run_test! do
          expect(product.reload.deleted_at).not_to be_nil
        end
      end

      # A store rule registered on 'products.destroy.validate' can refuse the
      # deletion outright — a product still under a supplier contract, or one
      # a live campaign points at.
      response '422', 'deletion refused by a store rule' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { product.prefixed_id }

        before do
          Spree.hooks.register('products.destroy.validate') do |workflow|
            workflow.errors.add(:base, :under_contract, message: 'This product is under an active supplier contract.')
            workflow.reject!
          end
        end

        after { Spree.hooks.clear! }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test! do
          expect(product.reload.deleted_at).to be_nil
        end
      end
    end
  end

  path '/api/v3/admin/products/{id}/clone' do
    parameter name: :id, in: :path, type: :string, required: true, description: 'Product ID'

    post 'Clone a product' do
      tags 'Products'
      admin_sdk_example 'products/clone'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Creates a draft copy of a product, named "COPY OF …", with its variants,
        prices, stock locations, images, categories, channels and tags; stock on
        hand starts at zero. Use it to start a similar product from an existing
        one instead of building it from scratch.
      DESC
      admin_scope :write, :products

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true

      response '201', 'product cloned' do
        before { spree_stock_locations(:warehouse).update!(propagate_all_variants: false) }

        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { product.prefixed_id }

        schema '$ref' => '#/components/schemas/Product'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).not_to eq(product.prefixed_id)
          expect(data['name']).to eq("COPY OF #{product.name}")
          expect(data['status']).to eq('draft')
        end
      end
    end
  end

  path '/api/v3/admin/products/bulk_status_update' do
    post 'Bulk-update product status' do
      tags 'Products'
      agent_tool false, reason: 'Writes the status column for many products at once, skipping the status workflows ' \
                                'and their events; products_activate, products_archive and products_draft run them.'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Sets `status` on each product in `ids`. Reindexes the affected products
        for search. Cross-store IDs are silently dropped. Returns counts.
      DESC
      admin_scope :write, :products

      admin_sdk_example 'products/bulk-status-update'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '200', 'products updated' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { { ids: [product.prefixed_id], status: 'archived' } }

        schema '$ref' => '#/components/schemas/BulkProductResult'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data).to eq('product_count' => 1, 'status' => 'archived')
          expect(product.reload.status).to eq('archived')
        end
      end

      response '422', 'invalid status' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { { ids: [product.prefixed_id], status: 'bogus' } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end

      response '200', 'cross-store products silently dropped' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:other_store_product) do
          Spree::Product.create!(
            name: "Product #{SecureRandom.hex(3)}",
            sku: "PRODUCT-#{SecureRandom.hex(3)}",
            status: 'active',
            prices: [{ currency: 'USD', amount: 19.99 }],
            store: Spree::Store.create!(name: "Other Store #{SecureRandom.hex(3)}", code: "other-#{SecureRandom.hex(3)}",
                                        url: "other#{SecureRandom.hex(3)}.example.com", mail_from_address: 'no-reply@example.com',
                                        default_currency: 'USD', supported_currencies: 'USD,EUR,GBP')
          )
        end
        let(:body) { { ids: [other_store_product.prefixed_id], status: 'archived' } }

        schema '$ref' => '#/components/schemas/BulkProductResult'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['product_count']).to eq(0)
          expect(other_store_product.reload.status).not_to eq('archived')
        end
      end
    end
  end

  path '/api/v3/admin/products/bulk_add_to_categories' do
    post 'Bulk-add products to categories' do
      tags 'Products'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Attaches each product in `ids` to every category (category) in `category_ids`.
        Categories from sibling stores are silently ignored.
      DESC
      admin_scope :write, :products

      admin_sdk_example 'products/bulk-add-to-categories'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '200', 'products added to categories' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:category) { Spree::Category.create!(name: "Category #{SecureRandom.hex(3)}") }
        let(:body) { { ids: [product.prefixed_id], category_ids: [category.prefixed_id] } }

        schema '$ref' => '#/components/schemas/BulkProductResult'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data).to eq('product_count' => 1, 'category_count' => 1)
          expect(product.reload.categories).to include(category)
        end
      end
    end
  end

  path '/api/v3/admin/products/bulk_remove_from_categories' do
    post 'Bulk-remove products from categories' do
      tags 'Products'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Detaches each product in `ids` from every category in `category_ids`.'
      admin_scope :write, :products

      admin_sdk_example 'products/bulk-remove-from-categories'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '200', 'products removed from categories' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:category) { Spree::Category.create!(name: "Category #{SecureRandom.hex(3)}") }
        let(:body) { { ids: [product.prefixed_id], category_ids: [category.prefixed_id] } }

        before { product.categories << category }

        schema '$ref' => '#/components/schemas/BulkProductResult'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data).to eq('product_count' => 1, 'category_count' => 1)
          expect(product.reload.categories).not_to include(category)
        end
      end
    end
  end

  path '/api/v3/admin/products/bulk_add_to_collections' do
    post 'Bulk-add products to collections' do
      tags 'Products'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Attaches each product in `ids` to every manual collection in `collection_ids`.
        Automatic (rule-based) and sibling-store collections are silently ignored.
      DESC
      admin_scope :write, :products

      admin_sdk_example 'products/bulk-add-to-collections'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '200', 'products added to collections' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:collection) { Spree::Collection.create!(name: "Collection #{SecureRandom.hex(3)}", store: store) }
        let(:body) { { ids: [product.prefixed_id], collection_ids: [collection.prefixed_id] } }

        schema '$ref' => '#/components/schemas/BulkProductResult'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data).to eq('product_count' => 1, 'collection_count' => 1)
          expect(product.reload.collections).to include(collection)
        end
      end
    end
  end

  path '/api/v3/admin/products/bulk_remove_from_collections' do
    post 'Bulk-remove products from collections' do
      tags 'Products'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Detaches each product in `ids` from every collection in `collection_ids`.'
      admin_scope :write, :products

      admin_sdk_example 'products/bulk-remove-from-collections'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '200', 'products removed from collections' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:collection) { Spree::Collection.create!(name: "Collection #{SecureRandom.hex(3)}", store: store) }
        let(:body) { { ids: [product.prefixed_id], collection_ids: [collection.prefixed_id] } }

        before { Spree::Collections::AddProducts.call(collections: [collection], products: [product]) }

        schema '$ref' => '#/components/schemas/BulkProductResult'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data).to eq('product_count' => 1, 'collection_count' => 1)
          expect(product.reload.collections).not_to include(collection)
        end
      end
    end
  end

  path '/api/v3/admin/products/bulk_add_to_channels' do
    post 'Bulk-add products to channels' do
      tags 'Products'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Publishes each product in `ids` on every channel in `channel_ids`. Idempotent —
        re-publishing on an existing channel is a no-op. Channels from sibling stores
        are silently ignored.
      DESC
      admin_scope :write, :products

      admin_sdk_example 'products/bulk-add-to-channels'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '200', 'products published on channels' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:channel) { Spree::Channel.create!(store: store, name: 'Wholesale', code: 'wholesale') }
        let(:body) { { ids: [product.prefixed_id], channel_ids: [channel.prefixed_id] } }

        schema '$ref' => '#/components/schemas/BulkProductResult'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data).to eq('product_count' => 1, 'channel_count' => 1)
          expect(channel.reload.products).to include(product)
        end
      end
    end
  end

  path '/api/v3/admin/products/bulk_remove_from_channels' do
    post 'Bulk-remove products from channels' do
      tags 'Products'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Unpublishes each product in `ids` from every channel in `channel_ids`.'
      admin_scope :write, :products

      admin_sdk_example 'products/bulk-remove-from-channels'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '200', 'products unpublished from channels' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:channel) { Spree::Channel.create!(store: store, name: 'Wholesale', code: 'wholesale') }
        let(:body) { { ids: [product.prefixed_id], channel_ids: [channel.prefixed_id] } }

        before { channel.add_products([product.id]) }

        schema '$ref' => '#/components/schemas/BulkProductResult'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data).to include('product_count' => 1, 'channel_count' => 1, 'removed' => 1)
          expect(channel.reload.products).not_to include(product)
        end
      end
    end
  end

  path '/api/v3/admin/products/bulk_add_tags' do
    post 'Bulk-add tags to products' do
      tags 'Products'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Adds each tag name in `tags` to every product in `ids`. Tags are upserted by name.'
      admin_scope :write, :products

      admin_sdk_example 'products/bulk-add-tags'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '200', 'tags added' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { { ids: [product.prefixed_id], tags: %w[summer sale] } }

        schema '$ref' => '#/components/schemas/BulkProductResult'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data).to eq('product_count' => 1, 'tag_count' => 2)
          expect(product.reload.tag_list).to include('summer', 'sale')
        end
      end
    end
  end

  path '/api/v3/admin/products/bulk_remove_tags' do
    post 'Bulk-remove tags from products' do
      tags 'Products'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Removes each tag in `tags` from every product in `ids`.'
      admin_scope :write, :products

      admin_sdk_example 'products/bulk-remove-tags'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '200', 'tags removed' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { { ids: [product.prefixed_id], tags: ['summer'] } }

        before { product.tag_list.add('summer'); product.save! }

        schema '$ref' => '#/components/schemas/BulkProductResult'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data).to eq('product_count' => 1, 'tag_count' => 1)
          expect(product.reload.tag_list).not_to include('summer')
        end
      end
    end
  end

  path '/api/v3/admin/products/bulk_destroy' do
    delete 'Bulk-delete products' do
      tags 'Products'
      agent_tool false, reason: 'Deletes many products in one call behind a single confirmation; delete_resource removes them one at a time.'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Soft-deletes each product in `ids`. Returns the count actually destroyed.'
      admin_scope :write, :products

      admin_sdk_example 'products/bulk-destroy'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '200', 'products deleted' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { { ids: [product.prefixed_id] } }

        schema '$ref' => '#/components/schemas/BulkProductResult'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data).to eq('product_count' => 1)
          expect(product.reload.deleted_at).not_to be_nil
        end
      end
    end
  end

  path '/api/v3/admin/products/{id}/approve' do
    parameter name: :id, in: :path, type: :string, required: true, description: 'Product ID'

    patch 'Approve a submitted product' do
      tags 'Products'
      admin_sdk_example 'products/approve'
      admin_operation :write, :products, description: <<~DESC
        Puts a product a seller submitted for review on sale, and closes the
        submission. Only a product awaiting review can be approved.
      DESC

      response '200', 'product approved' do
        let(:submitted) do
          Spree::Product.create!(
            name: "Product #{SecureRandom.hex(3)}",
            sku: "PRODUCT-#{SecureRandom.hex(3)}",
            prices: [{ currency: 'USD', amount: 19.99 }],
            store: store,
            status: 'proposed'
          )
        end
        let(:id) { submitted.prefixed_id }

        schema '$ref' => '#/components/schemas/Product'

        run_test! do |response|
          expect(JSON.parse(response.body)['status']).to eq('active')
        end
      end

      response '422', 'the product is not awaiting review' do
        let(:id) { product.prefixed_id }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/admin/products/{id}/reject' do
    parameter name: :id, in: :path, type: :string, required: true, description: 'Product ID'

    patch 'Reject a submitted product' do
      tags 'Products'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Turns down a product a seller submitted for review. The `reason` is
        sent back to the seller, who can fix the product and submit it again.
      DESC
      admin_scope :write, :products

      admin_sdk_example 'products/reject'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '200', 'product rejected' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:submitted) do
          Spree::Product.create!(
            name: "Product #{SecureRandom.hex(3)}",
            sku: "PRODUCT-#{SecureRandom.hex(3)}",
            prices: [{ currency: 'USD', amount: 19.99 }],
            store: store,
            status: 'proposed'
          )
        end
        let(:id) { submitted.prefixed_id }
        let(:body) { { reason: 'Photos are too dark' } }

        schema '$ref' => '#/components/schemas/Product'

        run_test! do |response|
          expect(JSON.parse(response.body)['status']).to eq('rejected')
          expect(submitted.reload.rejection_reason).to eq('Photos are too dark')
        end
      end
    end
  end

  path '/api/v3/admin/products/{id}/activate' do
    parameter name: :id, in: :path, type: :string, required: true, description: 'Product ID'

    patch 'Activate a product' do
      tags 'Products'
      admin_sdk_example 'products/activate'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Puts one product on sale. Runs the activation workflow, so its hooks and the `product.activated` event fire, which `bulk_status_update` does not. A product awaiting review is refused: approve or reject it instead.
      DESC
      admin_scope :write, :products

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true

      response '200', 'product active' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) do
          Spree::Product.create!(
            name: "Product #{SecureRandom.hex(3)}",
            sku: "PRODUCT-#{SecureRandom.hex(3)}",
            prices: [{ currency: 'USD', amount: 19.99 }],
            store: store,
            status: 'draft'
          ).prefixed_id
        end

        schema '$ref' => '#/components/schemas/Product'

        run_test! do |response|
          expect(JSON.parse(response.body)['status']).to eq('active')
        end
      end

      response '422', 'the product is awaiting review' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) do
          Spree::Product.create!(
            name: "Product #{SecureRandom.hex(3)}",
            sku: "PRODUCT-#{SecureRandom.hex(3)}",
            prices: [{ currency: 'USD', amount: 19.99 }],
            store: store,
            status: 'proposed'
          ).prefixed_id
        end

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test! do |response|
          expect(JSON.parse(response.body).dig('error', 'code')).to eq('product_in_review')
        end
      end
    end
  end

  path '/api/v3/admin/products/{id}/archive' do
    parameter name: :id, in: :path, type: :string, required: true, description: 'Product ID'

    patch 'Archive a product' do
      tags 'Products'
      admin_sdk_example 'products/archive'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Takes one product off sale and archives it; activating it puts it back on sale. Runs the archive workflow, so its hooks and its event fire. A product awaiting review is refused: approve or reject it instead.
      DESC
      admin_scope :write, :products

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true

      response '200', 'product archived' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) do
          Spree::Product.create!(
            name: "Product #{SecureRandom.hex(3)}",
            sku: "PRODUCT-#{SecureRandom.hex(3)}",
            prices: [{ currency: 'USD', amount: 19.99 }],
            store: store,
            status: 'active'
          ).prefixed_id
        end

        schema '$ref' => '#/components/schemas/Product'

        run_test! do |response|
          expect(JSON.parse(response.body)['status']).to eq('archived')
        end
      end

      response '422', 'the product is awaiting review' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) do
          Spree::Product.create!(
            name: "Product #{SecureRandom.hex(3)}",
            sku: "PRODUCT-#{SecureRandom.hex(3)}",
            prices: [{ currency: 'USD', amount: 19.99 }],
            store: store,
            status: 'proposed'
          ).prefixed_id
        end

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test! do |response|
          expect(JSON.parse(response.body).dig('error', 'code')).to eq('product_in_review')
        end
      end
    end
  end

  path '/api/v3/admin/products/{id}/draft' do
    parameter name: :id, in: :path, type: :string, required: true, description: 'Product ID'

    patch 'Move a product back to draft' do
      tags 'Products'
      admin_sdk_example 'products/draft'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Takes one product off sale, back to a draft. Runs the draft workflow, so its hooks and its event fire. A product awaiting review is refused: approve or reject it instead.
      DESC
      admin_scope :write, :products

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true

      response '200', 'product draft' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) do
          Spree::Product.create!(
            name: "Product #{SecureRandom.hex(3)}",
            sku: "PRODUCT-#{SecureRandom.hex(3)}",
            prices: [{ currency: 'USD', amount: 19.99 }],
            store: store,
            status: 'active'
          ).prefixed_id
        end

        schema '$ref' => '#/components/schemas/Product'

        run_test! do |response|
          expect(JSON.parse(response.body)['status']).to eq('draft')
        end
      end

      response '422', 'the product is awaiting review' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) do
          Spree::Product.create!(
            name: "Product #{SecureRandom.hex(3)}",
            sku: "PRODUCT-#{SecureRandom.hex(3)}",
            prices: [{ currency: 'USD', amount: 19.99 }],
            store: store,
            status: 'proposed'
          ).prefixed_id
        end

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test! do |response|
          expect(JSON.parse(response.body).dig('error', 'code')).to eq('product_in_review')
        end
      end
    end
  end

  path '/api/v3/admin/products/{product_id}/publications' do
    parameter name: :product_id, in: :path, type: :string, required: true, description: 'Product ID'

    get 'List product publications' do
      tags 'Products'
      admin_operation :read, :products, description: <<~DESC
        Lists the sales channels a product is published on, each with its optional publishing window.
        A product is sold on a channel only while a publication exists and its window is open.
      DESC
      admin_sdk_example 'products/publications/list'

      response '200', 'publications found' do
        let(:product_id) { product.prefixed_id }

        schema SwaggerSchemaHelpers.paginated('ProductPublication')

        run_test! do |response|
          expect(JSON.parse(response.body)['data'].pluck('channel_id')).to eq([store.default_channel.prefixed_id])
        end
      end
    end

    post 'Publish a product on a channel' do
      tags 'Products'
      admin_operation :write, :products, description: <<~DESC
        Publishes a product on a sales channel. Set `published_at` to schedule the launch and
        `unpublished_at` to take it down later; both are optional.
      DESC
      admin_sdk_example 'products/publications/create'
      request_body_for

      response '201', 'product published' do
        let(:product_id) { product.prefixed_id }
        let(:wholesale) { Spree::Channel.create!(store: store, name: 'Wholesale', code: 'wholesale') }
        let(:body) { { channel_id: wholesale.prefixed_id, published_at: '2030-01-01T09:00:00Z' } }

        run_test! do |response|
          expect(JSON.parse(response.body)).to include('channel_id' => wholesale.prefixed_id)
        end
      end

      response '422', 'already published on the channel' do
        let(:product_id) { product.prefixed_id }
        let(:body) { { channel_id: store.default_channel.prefixed_id } }

        schema SwaggerSchemaHelpers.ref('ErrorResponse')

        run_test!
      end
    end
  end

  path '/api/v3/admin/products/{product_id}/publications/{id}' do
    parameter name: :product_id, in: :path, type: :string, required: true, description: 'Product ID'
    parameter name: :id, in: :path, type: :string, required: true, description: 'Product publication ID'

    let(:product_id) { product.prefixed_id }
    let(:id) { product.product_publications.first.prefixed_id }

    patch 'Update a product publication' do
      tags 'Products'
      admin_operation :write, :products,
                      description: 'Changes when a product goes live on a channel, or when it comes down. The channel itself cannot be changed.'
      admin_sdk_example 'products/publications/update'
      request_body_for

      response '200', 'publication updated' do
        let(:body) { { unpublished_at: '2030-02-01T09:00:00Z' } }

        run_test! do |response|
          expect(JSON.parse(response.body)['unpublished_at']).to be_present
        end
      end
    end

    delete 'Unpublish a product from a channel' do
      tags 'Products'
      admin_operation :write, :products,
                      description: 'Takes a product off a sales channel. Shoppers on that channel stop seeing it straight away.'
      admin_sdk_example 'products/publications/delete'

      response '204', 'product unpublished' do
        run_test!
      end
    end
  end
end
