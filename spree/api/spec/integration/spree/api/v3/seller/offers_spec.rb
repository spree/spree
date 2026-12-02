# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Seller Offers API', type: :request, swagger_doc: 'api-reference/seller.yaml' do
  include_context 'API v3 Seller'

  let!(:master) do
    create(:product, name: 'Shared Lamp', store: store, status: 'active', open_to_sellers: true)
  end
  let!(:location) { create(:stock_location, store: store, seller: seller) }
  let!(:offer) do
    create(:variant, product: master, seller: seller, sku: 'OFFER-1', status: 'draft').tap do |variant|
      variant.set_price('USD', 9.99)
    end
  end

  path '/api/v3/seller/master_products' do
    get 'List the marketplace catalog' do
      tags 'Offers'
      produces 'application/json'
      security [bearer_auth: []]
      description <<~DESC
        The marketplace's own products a seller may list an offer against.

        Read only, and only the products the operator has opened to sellers —
        a product is closed until they say otherwise. Serialized exactly as
        the storefront sees it, so a seller compares the offers already on a
        product without seeing a rival's costs or warehouses.
      DESC

      seller_sdk_example 'master-products/list'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true
      parameter name: :page, in: :query, type: :integer, required: false, description: 'Page number'
      parameter name: :limit, in: :query, type: :integer, required: false, description: 'Records per page (max 100)'
      parameter name: :sort, in: :query, type: :string, required: false, description: 'Sort field; prefix with `-` for descending'

      response '200', 'catalog listed' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }

        run_test! do |response|
          data = JSON.parse(response.body)['data']
          expect(data.pluck('id')).to include(master.prefixed_id)
        end
      end
    end
  end

  path '/api/v3/seller/master_products/{id}' do
    get 'Get a catalog product' do
      tags 'Offers'
      produces 'application/json'
      security [bearer_auth: []]
      description <<~DESC
        One product the marketplace has opened to sellers, serialized as the
        storefront sees it.

        Expand `option_types.option_values` for the axes an offer must name a
        value on, and `variants` for the offers already listed. A product that
        is closed, inactive or owned by a seller answers 404.
      DESC

      seller_sdk_example 'master-products/get'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true, description: 'Master product ID'
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to include, e.g. `option_types.option_values,variants`'

      response '200', 'catalog product returned' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:id) { master.prefixed_id }
        let(:expand) { 'option_types.option_values' }

        run_test! do |response|
          expect(JSON.parse(response.body)['id']).to eq(master.prefixed_id)
        end
      end

      response '404', 'product not open to sellers' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:id) { create(:product, store: store, status: 'active', open_to_sellers: false).prefixed_id }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/seller/master_products/{master_product_id}/variants' do
    get 'List your offers on a product' do
      tags 'Offers'
      produces 'application/json'
      security [bearer_auth: []]
      description <<~DESC
        This seller's own offers on one of the marketplace's products. A
        rival's offer on the same product is never listed.
      DESC

      seller_sdk_example 'offers/list-for-product'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true
      parameter name: :master_product_id, in: :path, type: :string, required: true,
                description: 'Master product ID'
      parameter name: :page, in: :query, type: :integer, required: false, description: 'Page number'
      parameter name: :limit, in: :query, type: :integer, required: false, description: 'Records per page (max 100)'

      response '200', 'offers listed' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:master_product_id) { master.prefixed_id }

        run_test! do |response|
          data = JSON.parse(response.body)['data']
          expect(data.pluck('sku')).to eq(['OFFER-1'])
        end
      end
    end

    post 'List an offer' do
      tags 'Offers'
      consumes 'application/json'
      produces 'application/json'
      security [bearer_auth: []]
      description <<~DESC
        Lists this seller's own offer against one of the marketplace's
        products.

        The offer opens as a draft: putting it on sale is the marketplace's
        decision, asked for with `submit`. Name a value for every option type
        the product is sold by, chosen from the values that option type
        already defines. A stock level naming a warehouse that is not this
        seller's is refused with a 404, and no offer is created.
      DESC

      seller_sdk_example 'offers/create'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true
      parameter name: :master_product_id, in: :path, type: :string, required: true,
                description: 'Master product ID'
      request_body_for

      response '201', 'offer listed' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:master_product_id) { master.prefixed_id }
        let(:body) do
          {
            sku: 'OFFER-NEW',
            prices: [{ amount: '12.50', currency: 'USD' }],
            stock_levels: [{ stock_location_id: location.prefixed_id, count_on_hand: 4 }]
          }
        end

        run_test! do |response|
          json = JSON.parse(response.body)
          expect(json['sku']).to eq('OFFER-NEW')
          expect(json['status']).to eq('draft')
        end
      end
    end
  end

  path '/api/v3/seller/variants' do
    get 'List your offers' do
      tags 'Offers'
      produces 'application/json'
      security [bearer_auth: []]
      description <<~DESC
        Every offer this seller holds, across the marketplace's catalog.

        Rooted in the seller, so another seller's offer on the same product is
        never listed and its id answers 404. Expand `product` to name what
        each offer sits on.
      DESC

      seller_sdk_example 'offers/list'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true
      parameter name: :page, in: :query, type: :integer, required: false, description: 'Page number'
      parameter name: :limit, in: :query, type: :integer, required: false, description: 'Records per page (max 100)'
      parameter name: :sort, in: :query, type: :string, required: false, description: 'Sort field; prefix with `-` for descending'
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to include, e.g. `product`'

      response '200', 'offers listed' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }

        run_test! do |response|
          data = JSON.parse(response.body)['data']
          expect(data.pluck('sku')).to include('OFFER-1')
        end
      end
    end
  end

  path '/api/v3/seller/variants/{id}' do
    get 'Get an offer' do
      tags 'Offers'
      produces 'application/json'
      security [bearer_auth: []]
      description <<~DESC
        One of this seller's own offers. Another seller's offer answers 404.
      DESC

      seller_sdk_example 'offers/get'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true, description: 'Offer (variant) ID'
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to include, e.g. `prices,stock_levels,product`'

      response '200', 'offer returned' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:id) { offer.prefixed_id }

        run_test! do |response|
          expect(JSON.parse(response.body)['id']).to eq(offer.prefixed_id)
        end
      end

      response '404', "another seller's offer" do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:id) do
          rival = create(:seller, :approved, store: store)
          create(:variant, product: master, seller: rival, status: 'draft').prefixed_id
        end

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end

    patch 'Update an offer' do
      tags 'Offers'
      consumes 'application/json'
      produces 'application/json'
      security [bearer_auth: []]
      description <<~DESC
        Edits this seller's own offer.

        `status` and `seller_id` are not writable: an offer changes hands
        never, and it goes on sale by being approved. `prices` replaces the
        whole set of base prices, so resend every currency to keep.
      DESC

      seller_sdk_example 'offers/update'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true, description: 'Offer (variant) ID'
      request_body_for

      response '200', 'offer updated' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:id) { offer.prefixed_id }
        let(:body) { { prices: [{ currency: 'USD', amount: '16.50' }] } }

        run_test! do
          expect(offer.reload.price_in('USD').amount).to eq(16.5)
        end
      end
    end

    delete 'Delete an offer' do
      tags 'Offers'
      security [bearer_auth: []]
      description <<~DESC
        Removes this seller's own offer from the product.
      DESC

      seller_sdk_example 'offers/delete'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true, description: 'Offer (variant) ID'

      response '204', 'offer deleted' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:id) { offer.prefixed_id }

        run_test! do
          expect(Spree::Variant.find_by(id: offer.id)).to be_nil
        end
      end
    end
  end

  path '/api/v3/seller/variants/{id}/submit' do
    patch 'Submit an offer for review' do
      tags 'Offers'
      produces 'application/json'
      security [bearer_auth: []]
      description <<~DESC
        Asks the marketplace to put this offer on sale.

        Only a `draft` or `rejected` offer can be submitted, and it needs a
        price first. Where the store approves offers automatically it goes
        straight on sale; otherwise it waits as `proposed` until the operator
        decides. A 422 for an offer already `proposed` or `active` means it
        was submitted before: reload it rather than resubmitting.
      DESC

      seller_sdk_example 'offers/submit'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true, description: 'Offer (variant) ID'

      response '200', 'offer submitted' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:id) { offer.prefixed_id }

        run_test! do |response|
          expect(JSON.parse(response.body)['status']).to eq('proposed')
        end
      end

      response '422', 'offer cannot be submitted: no price, or not a draft or rejected offer' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:id) do
          create(:variant, product: master, seller: seller, status: 'draft').tap do |variant|
            variant.prices.destroy_all
          end.prefixed_id
        end

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/seller/variants/{id}/draft' do
    patch 'Move an offer back to draft' do
      tags 'Offers'
      produces 'application/json'
      security [bearer_auth: []]
      description <<~DESC
        Takes this seller's offer off sale, or out of review, while it is
        worked on. Withdrawing your own offer needs nobody's approval; it goes
        back on sale by being submitted again.
      DESC

      seller_sdk_example 'offers/draft'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true, description: 'Offer (variant) ID'

      response '200', 'offer moved to draft' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:id) do
          offer.update!(status: 'active')
          offer.prefixed_id
        end

        run_test! do |response|
          expect(JSON.parse(response.body)['status']).to eq('draft')
        end
      end
    end
  end

  path '/api/v3/seller/variants/{id}/archive' do
    patch 'Archive an offer' do
      tags 'Offers'
      produces 'application/json'
      security [bearer_auth: []]
      description <<~DESC
        Takes this seller's offer off sale for good. An archived offer can be
        moved back to draft, unless the seller has since listed the same
        option combination again.
      DESC

      seller_sdk_example 'offers/archive'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true, description: 'Offer (variant) ID'

      response '200', 'offer archived' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:id) { offer.prefixed_id }

        run_test! do |response|
          expect(JSON.parse(response.body)['status']).to eq('archived')
        end
      end
    end
  end
end
