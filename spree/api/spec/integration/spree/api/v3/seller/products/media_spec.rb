# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Seller Product Media API', type: :request, swagger_doc: 'api-reference/seller.yaml' do
  use_record_fixtures

  include_context 'API v3 Seller'

  let!(:product) { spree_products(:shirt).tap { |product| product.update!(seller: seller) } }
  let!(:media) { Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: product) }
  let(:Authorization) { "Bearer #{seller_jwt_token}" }
  let(:'X-Spree-Seller-Id') { seller.prefixed_id }
  let(:product_id) { product.prefixed_id }

  path '/api/v3/seller/products/{product_id}/media/{id}' do
    parameter name: :product_id, in: :path, type: :string, required: true, description: 'Product ID'
    parameter name: :id, in: :path, type: :string, required: true, description: 'Media ID'

    let(:id) { media.prefixed_id }

    delete 'Delete a product media file' do
      tags 'Products'
      security [bearer_auth: []]
      description <<~DESC
        Removes a file from the product's gallery. Updating the product never removes a file it
        was not sent, so this is the only way to take one off.
      DESC

      seller_sdk_example 'products/media/delete'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true

      response '204', 'media deleted' do
        run_test! do
          expect(Spree::Media.where(id: media.id)).to be_empty
        end
      end

      response '404', "another seller's product" do
        let(:product_id) do
          Spree::Product.create!(
            name: "Product #{SecureRandom.hex(3)}",
            sku: "PRODUCT-#{SecureRandom.hex(3)}",
            status: 'active',
            prices: [{ currency: 'USD', amount: 19.99 }],
            seller: Spree::Seller.create!(name: "Seller #{SecureRandom.hex(3)}", status: 'approved', terms_accepted_at: Time.current, store: store),
            store: store
          ).prefixed_id
        end

        run_test!
      end
    end
  end
end
