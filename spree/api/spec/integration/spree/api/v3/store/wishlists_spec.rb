# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Wishlists API', type: :request, swagger_doc: 'api-reference/store.yaml' do
  use_record_fixtures

  include_context 'API v3 Store'

  let!(:wishlist) { Spree::Wishlist.create!(customer: user, store: store, name: 'My Wishlist') }
  let!(:product) { spree_products(:shirt) }
  let!(:variant) { product.default_variant }
  let!(:wishlist_item) { Spree::WishlistItem.create!(wishlist: wishlist, variant: variant) }

  path '/api/v3/store/wishlists' do
    get 'List wishlists' do
      tags 'Wishlists'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Returns all wishlists for the authenticated customer'

      sdk_example 'wishlists/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      buying_company_parameter
      parameter name: 'Authorization', in: :header, type: :string, required: true
      parameter name: :page, in: :query, type: :integer, required: false
      parameter name: :limit, in: :query, type: :integer, required: false
      parameter name: :fields, in: :query, type: :string, required: false,
                description: 'Comma-separated list of fields to include (e.g., name,slug,price). id is always included.'
      filter_parameters_for

      response '200', 'wishlists found' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }

        schema type: :object,
               properties: {
                 data: { type: :array, items: { '$ref' => '#/components/schemas/Wishlist' } },
                 meta: { '$ref' => '#/components/schemas/PaginationMeta' }
               }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data'].size).to be >= 1
        end
      end

      response '401', 'unauthorized' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { '' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end

    post 'Create a wishlist' do
      tags 'Wishlists'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Creates a new wishlist for the customer'

      sdk_example 'wishlists/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true
      buying_company_parameter
      request_body_for

      response '201', 'wishlist created' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:body) { { name: 'Birthday Ideas', is_private: true } }

        schema '$ref' => '#/components/schemas/Wishlist'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['name']).to eq('Birthday Ideas')
          expect(data['is_private']).to be true
        end
      end

      response '422', 'validation error' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:body) { { name: '' } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/store/wishlists/{id}' do
    get 'Get a wishlist' do
      tags 'Wishlists'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]

      sdk_example 'wishlists/get'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      buying_company_parameter
      parameter name: 'Authorization', in: :header, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to expand (eg items.product to get wishlist items with associated products)'
      parameter name: :fields, in: :query, type: :string, required: false,
                description: 'Comma-separated list of fields to include (e.g., name,slug,price). id is always included.'

      response '200', 'wishlist found' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:id) { wishlist.to_param }

        schema '$ref' => '#/components/schemas/Wishlist'

        run_test!
      end

      response '404', 'wishlist not found' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:id) { 'non-existent' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end

    patch 'Update a wishlist' do
      tags 'Wishlists'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]

      sdk_example 'wishlists/update'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true
      buying_company_parameter
      parameter name: :id, in: :path, type: :string, required: true
      request_body_for

      response '200', 'wishlist updated' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:id) { wishlist.to_param }
        let(:body) { { name: 'Updated Name' } }

        schema '$ref' => '#/components/schemas/Wishlist'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['name']).to eq('Updated Name')
        end
      end
    end

    delete 'Delete a wishlist' do
      tags 'Wishlists'
      security [api_key: [], bearer_auth: []]

      sdk_example 'wishlists/delete'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true
      buying_company_parameter
      parameter name: :id, in: :path, type: :string, required: true

      response '204', 'wishlist deleted' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:id) { wishlist.to_param }

        run_test!
      end
    end
  end

  path '/api/v3/store/wishlists/{wishlist_id}/items' do
    post 'Add item to wishlist' do
      tags 'Wishlists'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Adds a variant to the wishlist'

      sdk_example 'wishlists/items-create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      buying_company_parameter
      parameter name: 'Authorization', in: :header, type: :string, required: true
      parameter name: :wishlist_id, in: :path, type: :string, required: true
      request_body_for

      response '201', 'item added' do
        let(:new_product) { create_product(name: 'Linen Shirt', sku: 'LINEN-SHIRT', channels: [store.default_channel]) }
        let(:new_variant) { new_product.default_variant }
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:wishlist_id) { wishlist.to_param }
        let(:body) { { variant_id: new_variant.prefixed_id, quantity: 1 } }

        schema '$ref' => '#/components/schemas/WishlistItem'

        run_test!
      end
    end
  end

  path '/api/v3/store/wishlists/{wishlist_id}/items/{id}' do
    patch 'Update a wishlist item' do
      tags 'Wishlists'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Changes the quantity of a wishlist item, or moves it to another variant'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      buying_company_parameter
      parameter name: 'Authorization', in: :header, type: :string, required: true
      parameter name: :wishlist_id, in: :path, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true
      request_body_for

      response '200', 'item updated' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:wishlist_id) { wishlist.to_param }
        let(:id) { wishlist_item.to_param }
        let(:body) { { quantity: 2 } }

        schema '$ref' => '#/components/schemas/WishlistItem'

        run_test! do |response|
          expect(JSON.parse(response.body)['quantity']).to eq(2)
        end
      end
    end

    delete 'Remove item from wishlist' do
      tags 'Wishlists'
      security [api_key: [], bearer_auth: []]

      sdk_example 'wishlists/items-delete'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true
      buying_company_parameter
      parameter name: :wishlist_id, in: :path, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true

      response '204', 'item removed' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:wishlist_id) { wishlist.to_param }
        let(:id) { wishlist_item.to_param }

        run_test!
      end

      response '404', 'item not found' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:wishlist_id) { wishlist.to_param }
        let(:id) { 'non-existent' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end
end
