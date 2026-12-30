# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Seller Fulfillments API', type: :request, swagger_doc: 'api-reference/seller.yaml' do
  use_record_fixtures

  include_context 'API v3 Seller'

  # The seeded role rather than the shared context's products-only one —
  # fulfilling is gated on the `fulfillments` permission.
  let(:seller_role) { seller.default_user_role }

  let!(:order) { spree_orders(:ready_to_ship).tap { |order| order.update!(seller: seller) } }
  let(:fulfillment) { order.fulfillments.first }
  let(:uploaded_label) do
    Spree::ShippingLabel.create!(
      owner: fulfillment, store: store, source: 'uploaded', status: 'purchased', carrier: 'ups', service: 'Ground',
      tracking_number: '1Z879E930346834440', cost: 7.25, currency: 'USD', format: 'pdf',
      file: { io: StringIO.new("%PDF-1.4\n%label\n"), filename: 'label.pdf', content_type: 'application/pdf' }
    )
  end

  # What the API reference shows for this order.
  before do
    order.update_columns(number: 'R123456789')
    fulfillment.update_columns(number: 'R123456789-F1')
    spree_products(:ready_to_ship_goods).update_columns(name: 'Denim Shirt', slug: 'denim-shirt')
    spree_variants(:ready_to_ship_goods).update_columns(sku: 'DENIM-SHIRT')
  end

  path '/api/v3/seller/orders/{order_id}/fulfillments' do
    parameter name: :order_id, in: :path, type: :string, description: 'Prefixed order ID'

    get 'List fulfillments' do
      tags 'Fulfillments'
      produces 'application/json'
      security [bearer_auth: []]
      description <<~DESC
        The parcels this seller owes on one order.

        Reached through the order, which is itself fetched through the acting
        seller — so a fulfillment on somebody else's order is unreachable
        whatever ids are sent.
      DESC

      seller_sdk_example 'order-fulfillments/list'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true
      filter_parameters_for

      response '200', 'fulfillments listed' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:order_id) { order.prefixed_id }

        schema type: :object,
               properties: {
                 data: { type: :array, items: { '$ref' => '#/components/schemas/Fulfillment' } }
               },
               required: %w[data]

        run_test! do |response|
          data = JSON.parse(response.body)['data']
          expect(data.map { |item| item['id'] }).to include(fulfillment.prefixed_id)
        end
      end
    end
  end

  path '/api/v3/seller/orders/{order_id}/fulfillments/{id}/fulfill' do
    parameter name: :order_id, in: :path, type: :string, description: 'Prefixed order ID'
    parameter name: :id, in: :path, type: :string, description: 'Prefixed fulfillment ID'

    patch 'Fulfill (ship) a parcel' do
      tags 'Fulfillments'
      consumes 'application/json'
      produces 'application/json'
      security [bearer_auth: []]
      description <<~DESC
        Marks the parcel shipped.

        This is the same workflow the marketplace operator runs, so the
        customer's dispatch email, the label purchase and any extension hooks
        happen exactly as they would had the operator shipped it.

        `items` narrows the dispatch to part of what the fulfillment holds; the
        remainder splits onto a new one. Omit it to ship the lot.
      DESC

      seller_sdk_example 'order-fulfillments/fulfill'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true
      request_body_for(required: false)

      response '200', 'parcel shipped' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:order_id) { order.prefixed_id }
        let(:id) { fulfillment.prefixed_id }
        let(:body) { { tracking: 'TRACK-1' } }

        schema '$ref' => '#/components/schemas/Fulfillment'

        run_test! do
          expect(fulfillment.reload).to be_fulfilled
          expect(fulfillment.tracking).to eq('TRACK-1')
        end
      end
    end
  end

  path '/api/v3/seller/orders/{order_id}/fulfillments/{id}' do
    parameter name: :order_id, in: :path, type: :string
    parameter name: :id, in: :path, type: :string

    get 'Show a fulfillment' do
      tags 'Fulfillments'
      produces 'application/json'
      security [bearer_auth: []]
      description "One of this seller's parcels: what it holds, where it ships from and how it is tracked."

      seller_sdk_example 'order-fulfillments/get'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true

      response '200', 'fulfillment found' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:order_id) { order.prefixed_id }
        let(:id) { fulfillment.prefixed_id }

        schema '$ref' => '#/components/schemas/Fulfillment'

        run_test! do |response|
          expect(JSON.parse(response.body)['id']).to eq(fulfillment.prefixed_id)
        end
      end
    end

    patch 'Update tracking' do
      tags 'Fulfillments'
      consumes 'application/json'
      produces 'application/json'
      security [bearer_auth: []]
      description <<~DESC
        Adds or corrects the tracking number and its carrier. Can also move the
        parcel to another of the seller's own stock locations, which quotes its
        rates again from there, or pick a different one of its quoted rates.
      DESC

      seller_sdk_example 'order-fulfillments/update'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true
      request_body_for

      response '200', 'tracking recorded' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:order_id) { order.prefixed_id }
        let(:id) { fulfillment.prefixed_id }
        let(:body) { { tracking: 'TRACK-2', tracking_carrier: 'ups' } }

        schema '$ref' => '#/components/schemas/Fulfillment'

        run_test! do
          expect(fulfillment.reload.tracking).to eq('TRACK-2')
        end
      end
    end
  end

  path '/api/v3/seller/orders/{order_id}/fulfillments/{id}/cancel' do
    parameter name: :order_id, in: :path, type: :string
    parameter name: :id, in: :path, type: :string

    patch 'Cancel a parcel' do
      tags 'Fulfillments'
      produces 'application/json'
      security [bearer_auth: []]
      description <<~DESC
        A parcel this seller is not going to send after all. The goods go back
        on the shelf and the carrier is stood down.
      DESC

      seller_sdk_example 'order-fulfillments/cancel'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true

      response '200', 'parcel canceled' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:order_id) { order.prefixed_id }
        let(:id) { fulfillment.prefixed_id }

        schema '$ref' => '#/components/schemas/Fulfillment'

        run_test! do
          expect(fulfillment.reload).to be_canceled
        end
      end
    end
  end

  path '/api/v3/seller/orders/{order_id}/fulfillments/{id}/split' do
    parameter name: :order_id, in: :path, type: :string
    parameter name: :id, in: :path, type: :string

    patch 'Split a parcel' do
      tags 'Fulfillments'
      consumes 'application/json'
      produces 'application/json'
      security [bearer_auth: []]
      description <<~DESC
        Moves part of what this parcel holds onto a new one, for goods leaving
        separately. Answers with every fulfillment on the order, since
        splitting rewrites more than one. Answers 422 when the parcel does not
        hold the variant, or holds fewer units of it than `quantity`.
      DESC

      seller_sdk_example 'order-fulfillments/split'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true
      request_body_for

      response '200', 'parcel split' do
        let!(:order) { spree_orders(:ready_to_ship_pair).tap { |order| order.update!(seller: seller) } }

        before do
          { ready_to_ship_pair_first_goods: 'Denim Jacket', ready_to_ship_pair_second_goods: 'Canvas Tote' }.each do |label, name|
            spree_products(label).update_columns(name: name, slug: name.parameterize)
            spree_variants(label).update_columns(sku: name.parameterize.upcase)
          end
        end

        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:order_id) { order.prefixed_id }
        let(:id) { fulfillment.prefixed_id }
        let(:body) { { variant_id: fulfillment.fulfillment_items.first.variant.prefixed_id, quantity: 1 } }

        schema SwaggerSchemaHelpers.list(SwaggerSchemaHelpers.ref('Fulfillment'))

        run_test! do |response|
          expect(JSON.parse(response.body)['data'].size).to eq(2)
        end
      end

      response '422', 'quantity is more than the parcel holds of the variant' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:order_id) { order.prefixed_id }
        let(:id) { fulfillment.prefixed_id }
        let(:variant) { fulfillment.fulfillment_items.first.variant }
        let(:body) { { variant_id: variant.prefixed_id, quantity: fulfillment.fulfillment_items.where(variant: variant).sum(:quantity) + 1 } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test! do |response|
          expect(JSON.parse(response.body)['error']['message']).to start_with('Quantity is more than')
        end
      end
    end
  end

  path '/api/v3/seller/orders/{order_id}/fulfillments/{fulfillment_id}/deliveries' do
    parameter name: :order_id, in: :path, type: :string, description: 'Prefixed order ID'
    parameter name: :fulfillment_id, in: :path, type: :string, description: 'Prefixed fulfillment ID'

    get 'List deliveries' do
      tags 'Fulfillments'
      produces 'application/json'
      security [bearer_auth: []]
      description "The consignments of one of this seller's parcels, one per tracking number, with each carrier status."

      seller_sdk_example 'order-deliveries/list'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true
      parameter name: :page, in: :query, type: :integer, required: false, description: 'Page number'
      parameter name: :limit, in: :query, type: :integer, required: false, description: 'Records per page (max 100)'
      filter_parameters_for

      response '200', 'deliveries listed' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:order_id) { order.prefixed_id }
        let(:fulfillment_id) { fulfillment.prefixed_id }

        schema SwaggerSchemaHelpers.paginated('Delivery')

        run_test! do |response|
          data = JSON.parse(response.body)['data']
          expect(data.map { |item| item['id'] }).to match_array(fulfillment.deliveries.map(&:prefixed_id))
          expect(data).not_to be_empty
        end
      end
    end

    post 'Add a delivery' do
      tags 'Fulfillments'
      consumes 'application/json'
      produces 'application/json'
      security [bearer_auth: []]
      description 'Adds a tracked consignment to the parcel: a second box, or a freight number covering several pallets.'

      seller_sdk_example 'order-deliveries/create'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true
      request_body_for

      response '201', 'delivery added' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:order_id) { order.prefixed_id }
        let(:fulfillment_id) { fulfillment.prefixed_id }
        let(:body) { { tracking_number: '1Z879E930346834440', carrier: 'ups' } }

        schema '$ref' => '#/components/schemas/Delivery'

        run_test! do |response|
          expect(JSON.parse(response.body)['tracking_number']).to eq('1Z879E930346834440')
        end
      end
    end
  end

  path '/api/v3/seller/orders/{order_id}/fulfillments/{fulfillment_id}/deliveries/{id}' do
    parameter name: :order_id, in: :path, type: :string, description: 'Prefixed order ID'
    parameter name: :fulfillment_id, in: :path, type: :string, description: 'Prefixed fulfillment ID'
    parameter name: :id, in: :path, type: :string, description: 'Prefixed delivery ID'

    get 'Show a delivery' do
      tags 'Fulfillments'
      produces 'application/json'
      security [bearer_auth: []]
      description "One consignment of one of this seller's parcels, with its tracking number and carrier status."

      seller_sdk_example 'order-deliveries/get'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true

      response '200', 'delivery found' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:order_id) { order.prefixed_id }
        let(:fulfillment_id) { fulfillment.prefixed_id }
        let(:id) { fulfillment.deliveries.first.prefixed_id }

        schema '$ref' => '#/components/schemas/Delivery'

        run_test! do |response|
          expect(JSON.parse(response.body)['id']).to eq(fulfillment.deliveries.first.prefixed_id)
        end
      end
    end

    patch 'Correct a delivery' do
      tags 'Fulfillments'
      consumes 'application/json'
      produces 'application/json'
      security [bearer_auth: []]
      description 'Corrects the tracking number, carrier or link. A corrected number starts the carrier journey over.'

      seller_sdk_example 'order-deliveries/update'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true
      request_body_for

      response '200', 'delivery updated' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:order_id) { order.prefixed_id }
        let(:fulfillment_id) { fulfillment.prefixed_id }
        let(:id) { fulfillment.deliveries.first.prefixed_id }
        let(:body) { { tracking_number: 'CORRECTED-1' } }

        schema '$ref' => '#/components/schemas/Delivery'

        run_test! do |response|
          expect(JSON.parse(response.body)['tracking_number']).to eq('CORRECTED-1')
        end
      end
    end

    delete 'Delete a delivery' do
      tags 'Fulfillments'
      produces 'application/json'
      security [bearer_auth: []]
      description 'Removes a consignment entered by mistake. One that a label created is refused — delete the label instead.'

      seller_sdk_example 'order-deliveries/delete'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true

      response '204', 'delivery deleted' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:order_id) { order.prefixed_id }
        let(:fulfillment_id) { fulfillment.prefixed_id }
        let!(:delivery) { fulfillment.deliveries.first }
        let(:id) { delivery.prefixed_id }

        run_test! do
          expect(Spree::Delivery.exists?(delivery.id)).to be(false)
        end
      end
    end
  end

  path '/api/v3/seller/orders/{order_id}/fulfillments/{fulfillment_id}/labels' do
    parameter name: :order_id, in: :path, type: :string, description: 'Prefixed order ID'
    parameter name: :fulfillment_id, in: :path, type: :string, description: 'Prefixed fulfillment ID'

    get 'List shipping labels' do
      tags 'Fulfillments'
      produces 'application/json'
      security [bearer_auth: []]
      description "Every label bought or uploaded for one of this seller's parcels, refunded ones included."

      seller_sdk_example 'order-labels/list'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true
      parameter name: :page, in: :query, type: :integer, required: false, description: 'Page number'
      parameter name: :limit, in: :query, type: :integer, required: false, description: 'Records per page (max 100)'
      filter_parameters_for

      response '200', 'labels listed' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:order_id) { order.prefixed_id }
        let(:fulfillment_id) { fulfillment.prefixed_id }
        let!(:shipping_label) do
          Spree::ShippingLabel.create!(
            source: 'purchased',
            status: 'purchased',
            carrier: 'ups',
            service: 'Ground',
            tracking_number: '1Z879E930346834440',
            external_id: 'shp_1',
            cost: 7.25,
            currency: 'USD',
            format: 'pdf',
            owner: fulfillment,
            store: store
          )
        end

        schema SwaggerSchemaHelpers.paginated('ShippingLabel')

        run_test! do |response|
          data = JSON.parse(response.body)['data']
          expect(data.map { |item| item['id'] }).to eq([shipping_label.prefixed_id])
        end
      end
    end

    post 'Upload a shipping label' do
      tags 'Fulfillments'
      consumes 'application/json'
      produces 'application/json'
      security [bearer_auth: []]
      description <<~DESC
        Records a label the seller bought elsewhere. Upload the file with
        `POST /files` first and send its `signed_id` as `file_signed_id`.
        Buying a label needs the marketplace's carrier account, so a request
        without a file is refused.
      DESC

      seller_sdk_example 'order-labels/upload'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true
      request_body_for

      response '201', 'label recorded' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:order_id) { order.prefixed_id }
        let(:fulfillment_id) { fulfillment.prefixed_id }
        let(:signed_file) do
          ActiveStorage::Blob.create_and_upload!(
            io: StringIO.new("%PDF-1.4\n%label\n"), filename: 'label.pdf', content_type: 'application/pdf',
            service_name: Spree.private_storage_service_name
          ).signed_id
        end
        let(:body) { { file_signed_id: signed_file, tracking_number: 'SELLER-LBL-1', cost: '4.20', currency: 'USD' } }

        before { fulfillment.deliveries.destroy_all }

        schema '$ref' => '#/components/schemas/ShippingLabel'

        run_test! do |response|
          expect(JSON.parse(response.body)['source']).to eq('uploaded')
        end
      end
    end
  end

  path '/api/v3/seller/orders/{order_id}/fulfillments/{fulfillment_id}/labels/{id}' do
    parameter name: :order_id, in: :path, type: :string, description: 'Prefixed order ID'
    parameter name: :fulfillment_id, in: :path, type: :string, description: 'Prefixed fulfillment ID'
    parameter name: :id, in: :path, type: :string, description: 'Prefixed shipping label ID'

    get 'Show a shipping label' do
      tags 'Fulfillments'
      produces 'application/json'
      security [bearer_auth: []]
      description "One label on one of this seller's parcels, with the link to print it."

      seller_sdk_example 'order-labels/get'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true

      response '200', 'label found' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:order_id) { order.prefixed_id }
        let(:fulfillment_id) { fulfillment.prefixed_id }
        let(:id) { uploaded_label.prefixed_id }

        schema '$ref' => '#/components/schemas/ShippingLabel'

        run_test! do |response|
          expect(JSON.parse(response.body)['id']).to eq(uploaded_label.prefixed_id)
        end
      end
    end

    delete 'Delete an uploaded label' do
      tags 'Fulfillments'
      produces 'application/json'
      security [bearer_auth: []]
      description <<~DESC
        Removes a label uploaded by mistake, so the right one can be uploaded
        in its place. A label the marketplace bought has postage to refund, so
        only the operator can remove it.
      DESC

      seller_sdk_example 'order-labels/delete'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true

      response '204', 'label deleted' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:order_id) { order.prefixed_id }
        let(:fulfillment_id) { fulfillment.prefixed_id }
        let(:id) { uploaded_label.prefixed_id }

        run_test! do
          expect(Spree::ShippingLabel.exists?(uploaded_label.id)).to be(false)
        end
      end
    end
  end

  path '/api/v3/seller/orders/{order_id}/fulfillments/{fulfillment_id}/labels/{id}/download' do
    parameter name: :order_id, in: :path, type: :string, description: 'Prefixed order ID'
    parameter name: :fulfillment_id, in: :path, type: :string, description: 'Prefixed fulfillment ID'
    parameter name: :id, in: :path, type: :string, description: 'Prefixed shipping label ID'

    get 'Download a shipping label' do
      tags 'Fulfillments'
      produces 'application/pdf', 'image/png', 'application/octet-stream'
      security [bearer_auth: []]
      description <<~DESC
        Streams the label file for printing.

        Served through the API rather than from a storage URL, so the seller's
        own session authorizes every download.
      DESC

      seller_sdk_example 'order-labels/download'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true

      response '200', 'label file streamed' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:order_id) { order.prefixed_id }
        let(:fulfillment_id) { fulfillment.prefixed_id }
        let(:id) { uploaded_label.prefixed_id }

        schema type: :string, format: :binary

        run_test! do |response|
          expect(response.body).to start_with('%PDF')
        end
      end
    end
  end

  path '/api/v3/seller/tracking_carriers' do
    get 'List tracking carriers' do
      tags 'Fulfillments'
      produces 'application/json'
      security [bearer_auth: []]
      description <<~DESC
        The carriers a tracking number can be pinned to, from the registry —
        so a carrier an extension adds appears without a client change.
      DESC

      seller_sdk_example 'tracking-carriers/list'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true

      response '200', 'carriers listed' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }

        schema type: :object,
               properties: {
                 data: {
                   type: :array,
                   items: {
                     type: :object,
                     properties: {
                       id: { type: :string },
                       name: { type: :string },
                       country: {
                         type: :string, nullable: true,
                         description: 'ISO 3166-1 alpha-2 code of the one country the carrier serves; null when it works everywhere.'
                       }
                     },
                     required: %w[id name]
                   }
                 }
               },
               required: %w[data]

        run_test!
      end
    end
  end
end
