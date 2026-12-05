# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Cart Purchase Order Document API', type: :request, swagger_doc: 'api-reference/store.yaml' do
  include_context 'API v3 Store'

  let(:cart) { create(:cart_with_line_items, store: store, customer: user) }

  path '/api/v3/store/carts/{cart_id}/po_document' do
    parameter name: :cart_id, in: :path, type: :string, required: true, description: 'Cart prefixed ID'

    post 'Upload a purchase order document' do
      tags 'Carts'
      consumes 'application/json'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }, { api_key: [], order_token: [] }]
      description <<~DESC
        Prepares an upload for the buyer's signed purchase order document. Send the
        file's metadata, then `PUT` the bytes to `upload.url` with exactly
        `upload.headers`, and attach the file by sending the returned `signed_id` as
        `po_document_signed_id` on a cart update. Files are stored privately.
        `checksum` is the file's MD5 digest, base64-encoded. Returns 422 when the
        declared size or type is not accepted for a purchase order.
      DESC

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: false
      parameter name: 'x-spree-token', in: :header, type: :string, required: false
      request_body_for

      response '201', 'upload target created (guest via cart token)' do
        let(:cart) { create(:cart_with_line_items, store: store, customer: nil) }
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { cart.token }
        let(:cart_id) { cart.prefixed_id }
        let(:body) do
          {
            filename: 'purchase-order.pdf',
            content_type: 'application/pdf',
            byte_size: 48_210,
            checksum: Digest::MD5.base64digest('purchase order')
          }
        end

        schema SwaggerSchemaHelpers.ref('FileUpload')

        run_test! do |response|
          expect(JSON.parse(response.body)['signed_id']).to be_present
        end
      end

      response '201', 'upload target created' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:cart_id) { cart.prefixed_id }
        let(:body) do
          {
            filename: 'purchase-order.pdf',
            content_type: 'application/pdf',
            byte_size: 48_210,
            checksum: Digest::MD5.base64digest('purchase order')
          }
        end

        schema SwaggerSchemaHelpers.ref('FileUpload')

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['signed_id']).to be_present
          expect(data['visibility']).to eq('private')
        end
      end
    end

    get 'Download the purchase order document' do
      tags 'Carts'
      produces 'application/octet-stream'
      security [{ api_key: [], bearer_auth: [] }, { api_key: [], order_token: [] }]
      description 'Streams the purchase order document attached to the cart. Returns 404 when the cart has none.'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: false,
                description: 'Bearer token for authenticated customers'
      parameter name: 'x-spree-token', in: :header, type: :string, required: false,
                description: 'Cart token for guest access'

      response '200', 'the file (guest via cart token)' do
        let(:cart) { create(:cart_with_line_items, store: store, customer: nil) }
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { cart.token }
        let(:cart_id) { cart.prefixed_id }

        before { cart.po_document.attach(io: StringIO.new('%PDF-1.4 purchase order'), filename: 'po.pdf', content_type: 'application/pdf') }

        schema type: :string, format: :binary

        run_test! { |response| expect(response.body).to start_with('%PDF') }
      end

      response '200', 'the file' do
        let(:'x-spree-api-key') { api_key.token }
        let(:Authorization) { "Bearer #{jwt_token}" }
        let(:cart_id) { cart.prefixed_id }

        before { cart.po_document.attach(io: StringIO.new('%PDF-1.4 purchase order'), filename: 'po.pdf', content_type: 'application/pdf') }

        schema type: :string, format: :binary

        run_test! { |response| expect(response.body).to start_with('%PDF') }
      end
    end

    delete 'Remove the purchase order document' do
      tags 'Carts'
      security [{ api_key: [], bearer_auth: [] }, { api_key: [], order_token: [] }]
      description 'Detaches the purchase order document from the cart. Returns 404 when the cart has none.'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: false,
                description: 'Bearer token for authenticated customers'
      parameter name: 'x-spree-token', in: :header, type: :string, required: false,
                description: 'Cart token for guest access'

      response '204', 'document removed (guest via cart token)' do
        let(:cart) { create(:cart_with_line_items, store: store, customer: nil) }
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { cart.token }
        let(:cart_id) { cart.prefixed_id }

        before { cart.po_document.attach(io: StringIO.new('%PDF-1.4 purchase order'), filename: 'po.pdf', content_type: 'application/pdf') }

        run_test! { expect(cart.reload.po_document).not_to be_attached }
      end

      response '204', 'document removed' do
        let(:'x-spree-api-key') { api_key.token }
        let(:Authorization) { "Bearer #{jwt_token}" }
        let(:cart_id) { cart.prefixed_id }

        before { cart.po_document.attach(io: StringIO.new('%PDF-1.4 purchase order'), filename: 'po.pdf', content_type: 'application/pdf') }

        run_test! { expect(cart.reload.po_document).not_to be_attached }
      end
    end
  end
end
