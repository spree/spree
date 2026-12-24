# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Admin Categories API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  use_record_fixtures

  include_context 'API v3 Admin'

  # A top-level category — parentless, store-owned, no taxonomy.
  let!(:category) { Spree::Category.create!(name: 'Clothing', store: store, channels: [store.default_channel]) }
  let(:Authorization) { "Bearer #{admin_jwt_token}" }

  path '/api/v3/admin/categories' do
    get 'List categories' do
      tags 'Categories'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Returns a paginated list of the store\'s categories (manual hierarchical taxons; rule-based collections are excluded).'
      admin_scope :read, :categories

      admin_sdk_example 'categories/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :page, in: :query, type: :integer, required: false, description: 'Page number'
      parameter name: :limit, in: :query, type: :integer, required: false, description: 'Number of records per page'
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to expand (e.g., children, parent, ancestors).'
      filter_parameters_for

      response '200', 'categories found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        schema SwaggerSchemaHelpers.paginated('Category')

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data']).to be_an(Array)
        end
      end
    end

    post 'Create a category' do
      tags 'Categories'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Creates a category. Nests under the parent when parent_id is given, otherwise creates a top-level category.'
      admin_scope :write, :categories

      admin_sdk_example 'categories/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      request_body_for

      response '201', 'category created' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { { name: 'Shirts', parent_id: category.prefixed_id } }

        schema '$ref' => '#/components/schemas/Category'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['name']).to eq('Shirts')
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

  path '/api/v3/admin/categories/{id}' do
    get 'Get a category' do
      tags 'Categories'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Returns a single category by ID.'
      admin_scope :read, :categories

      admin_sdk_example 'categories/get'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Category ID'
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to expand (e.g., children, parent, ancestors).'

      response '200', 'category found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { category.prefixed_id }

        schema '$ref' => '#/components/schemas/Category'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to eq(category.prefixed_id)
        end
      end

      response '404', 'category not found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { 'ctg_nonexistent' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end

    patch 'Update a category' do
      tags 'Categories'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Updates a category.'
      admin_scope :write, :categories

      admin_sdk_example 'categories/update'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Category ID'
      request_body_for

      response '200', 'category updated' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { category.prefixed_id }
        let(:body) { { name: 'Apparel' } }

        schema '$ref' => '#/components/schemas/Category'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['name']).to eq('Apparel')
        end
      end
    end

    delete 'Delete a category' do
      tags 'Categories'
      security [api_key: [], bearer_auth: []]
      description 'Deletes a category and its descendants.'
      admin_scope :write, :categories

      admin_sdk_example 'categories/delete'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Category ID'

      response '204', 'category deleted' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { category.prefixed_id }

        run_test!
      end
    end
  end

  path '/api/v3/admin/categories/{id}/reposition' do
    patch 'Reposition a category' do
      tags 'Categories'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Moves a category to a new parent and/or index within the tree.'
      admin_scope :write, :categories

      admin_sdk_example 'categories/reposition'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Category ID'
      request_body_for

      response '200', 'category repositioned' do
        let!(:other) { Spree::Category.create!(name: 'Footwear', store: store, channels: [store.default_channel]) }
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { other.prefixed_id }
        let(:body) { { new_parent_id: category.prefixed_id, new_position: 0 } }

        schema '$ref' => '#/components/schemas/Category'

        run_test!
      end
    end
  end

  path '/api/v3/admin/categories/{category_id}/products' do
    get 'List category products' do
      tags 'Categories'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Products classified under the category, ordered by their classification position.'
      admin_scope :read, :categories

      admin_sdk_example 'category-products/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :category_id, in: :path, type: :string, required: true, description: 'Category ID'
      filter_parameters_for

      response '200', 'products found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:category_id) { category.prefixed_id }

        schema SwaggerSchemaHelpers.paginated('Product')

        run_test!
      end
    end

    post 'Add products to a category' do
      tags 'Categories'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Classifies products under the category in bulk (appended to the end). ' \
                  'Already-classified products are skipped; the count reports what was added.'
      admin_scope :write, :categories

      admin_sdk_example 'category-products/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :category_id, in: :path, type: :string, required: true, description: 'Category ID'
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
        let(:category_id) { category.prefixed_id }
        let(:body) { { product_ids: [product.prefixed_id] } }

        schema '$ref' => '#/components/schemas/ProductMembershipResult'

        run_test! do |response|
          expect(JSON.parse(response.body)['added_count']).to eq(1)
        end
      end
    end

    delete 'Remove products from a category' do
      tags 'Categories'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Removes products from the category\'s manual classification in bulk. ' \
                  'Ids that are not classified are ignored; the count reports what was removed.'
      admin_scope :write, :categories

      admin_sdk_example 'category-products/delete'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :category_id, in: :path, type: :string, required: true, description: 'Category ID'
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
        let(:category_id) { category.prefixed_id }
        let(:body) { { product_ids: [product.prefixed_id] } }

        before { Spree::ProductCategory.create!(category: category, product: product, position: 1) }

        schema '$ref' => '#/components/schemas/ProductMembershipResult'

        run_test! do |response|
          expect(JSON.parse(response.body)['removed_count']).to eq(1)
        end
      end
    end
  end

  path '/api/v3/admin/categories/{category_id}/products/{id}/reposition' do
    patch 'Reposition a category product' do
      tags 'Categories'
      operationId 'categories_reposition_product'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Moves a product to a new index among the category\'s products.'
      admin_scope :write, :categories

      admin_sdk_example 'category-products/reposition'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :category_id, in: :path, type: :string, required: true, description: 'Category ID'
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
        let(:category_id) { category.prefixed_id }
        let(:id) { product.prefixed_id }
        let(:body) { { new_position: 0 } }

        before { Spree::ProductCategory.create!(category: category, product: product, position: 1) }

        run_test!
      end
    end
  end

  path '/api/v3/admin/categories/{category_id}/publications' do
    get 'List category publications' do
      tags 'Categories'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Lists the sales channels a category is published on, each with its optional publishing window. ' \
                  'A category appears on a channel\'s storefront only while it and every parent category have a publication there ' \
                  'with an open window.'
      admin_scope :read, :categories

      admin_sdk_example 'categories/publications/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :category_id, in: :path, type: :string, required: true, description: 'Category ID'

      response '200', 'publications found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:category_id) { category.prefixed_id }

        schema SwaggerSchemaHelpers.paginated('CategoryPublication')

        run_test! do |response|
          channel_ids = JSON.parse(response.body)['data'].pluck('channel_id')
          expect(channel_ids).to include(store.default_channel.prefixed_id)
        end
      end

      response '404', 'category not found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:category_id) { 'ctg_missing' }

        schema SwaggerSchemaHelpers.ref('ErrorResponse')

        run_test!
      end
    end

    post 'Publish a category on a channel' do
      tags 'Categories'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Publishes a category on a sales channel so shoppers on that channel can see it and the subcategories published there. ' \
                  'Set `published_at` to schedule the launch and `unpublished_at` to take it down later; both are optional.'
      admin_scope :write, :categories

      admin_sdk_example 'categories/publications/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :category_id, in: :path, type: :string, required: true, description: 'Category ID'
      request_body_for

      let(:unpublished) { Spree::Category.create!(name: 'Outdoor', store: store) }

      response '201', 'category published' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:category_id) { unpublished.prefixed_id }
        let(:body) { { channel_id: store.default_channel.prefixed_id, published_at: '2030-01-01T09:00:00Z' } }

        schema SwaggerSchemaHelpers.ref('CategoryPublication')

        run_test! do |response|
          expect(JSON.parse(response.body)).to include('channel_id' => store.default_channel.prefixed_id)
        end
      end

      response '422', 'already published on the channel' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:category_id) { category.prefixed_id }
        let(:body) { { channel_id: store.default_channel.prefixed_id } }

        schema SwaggerSchemaHelpers.ref('ErrorResponse')

        run_test!
      end
    end
  end

  path '/api/v3/admin/categories/{category_id}/publications/{id}' do
    patch 'Update a category publication' do
      tags 'Categories'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Changes when a category goes live on a channel, or when it comes down. The channel itself cannot be changed.'
      admin_scope :write, :categories

      admin_sdk_example 'categories/publications/update'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :category_id, in: :path, type: :string, required: true, description: 'Category ID'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Category publication ID'
      request_body_for

      response '200', 'publication updated' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:category_id) { category.prefixed_id }
        let(:id) { category.publications.first.prefixed_id }
        let(:body) { { unpublished_at: '2030-02-01T09:00:00Z' } }

        schema SwaggerSchemaHelpers.ref('CategoryPublication')

        run_test! do |response|
          expect(JSON.parse(response.body)['unpublished_at']).to be_present
        end
      end
    end

    delete 'Unpublish a category from a channel' do
      tags 'Categories'
      security [api_key: [], bearer_auth: []]
      description 'Takes a category off a sales channel. Shoppers on that channel stop seeing it and its subcategories straight away.'
      admin_scope :write, :categories

      admin_sdk_example 'categories/publications/delete'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :category_id, in: :path, type: :string, required: true, description: 'Category ID'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Category publication ID'

      response '204', 'category unpublished' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:category_id) { category.prefixed_id }
        let(:id) { category.publications.first.prefixed_id }

        run_test!
      end
    end
  end
end
