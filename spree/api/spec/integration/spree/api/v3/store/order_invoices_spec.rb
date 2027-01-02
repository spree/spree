# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Order Invoices API', type: :request, swagger_doc: 'api-reference/store.yaml' do
  use_record_fixtures

  include_context 'API v3 Store'

  let(:order) { spree_orders(:placed).tap { |order| order.update!(customer: user) } }
  let(:order_id) { order.prefixed_id }
  let(:issuer) do
    Spree::BusinessEntity.create!(
      name: 'Acme Trading GmbH',
      registration_number: 'HRB 123456',
      address: Spree::Address.new(address1: '1 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118')
    )
  end
  let!(:invoice) do
    Spree::Invoice.create!(
      order: order, store: store, issuer: issuer, kind: 'invoice', source: 'uploaded', number: 'INV-2026-0001',
      issued_on: Date.current, currency: 'USD', total: 100, net_total: 81.30, tax_total: 18.70,
      file: { io: StringIO.new("%PDF-1.4\n%invoice\n%%EOF\n"), filename: 'INV-2026-0001.pdf', content_type: 'application/pdf' }
    )
  end

  def create_document(**attributes)
    Spree::OrderDocument.create!(
      order: order, store: store, label: 'Signed purchase order',
      file: { io: StringIO.new("%PDF-1.4\n%doc\n%%EOF\n"), filename: 'po.pdf', content_type: 'application/pdf' },
      **attributes
    )
  end

  path '/api/v3/store/orders/{order_id}/invoices' do
    parameter name: :order_id, in: :path, type: :string, required: true

    get "List the order's invoices" do
      tags 'Orders'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }, { api_key: [], order_token: [] }]
      description "The invoices, receipts and credit notes on one of the customer's orders. Accessible via JWT or the order token header for guests."
      sdk_example 'order-invoices/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: false
      parameter name: 'x-spree-token', in: :header, type: :string, required: false
      pagination_parameters
      filter_parameters_for

      response '200', 'invoices listed (guest via order token)' do
        let(:order) { spree_orders(:placed).tap { |order| order.update!(customer: nil, email: 'guest@example.com') } }
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { order.token }

        schema SwaggerSchemaHelpers.paginated('Invoice')

        run_test! do |response|
          expect(JSON.parse(response.body)['data'].pluck('id')).to eq([invoice.prefixed_id])
        end
      end

      response '200', 'invoices listed' do
        let(:'x-spree-api-key') { api_key.token }
        let(:Authorization) { "Bearer #{jwt_token}" }

        schema SwaggerSchemaHelpers.paginated('Invoice')

        run_test! do |response|
          row = JSON.parse(response.body)['data'].first
          expect(row).to include('id' => invoice.prefixed_id, 'issuer_type' => 'business_entity')
          expect(row).not_to have_key('source')
          expect(row['download_url']).to eq("/api/v3/store/orders/#{order.prefixed_id}/invoices/#{invoice.prefixed_id}/download")
        end
      end

      response '404', "somebody else's order" do
        let(:'x-spree-api-key') { api_key.token }
        let(:Authorization) { "Bearer #{jwt_token}" }
        let(:order_id) { spree_orders(:other_placed).prefixed_id }

        run_test!
      end
    end
  end

  path '/api/v3/store/orders/{order_id}/invoices/{id}/download' do
    parameter name: :order_id, in: :path, type: :string, required: true
    parameter name: :id, in: :path, type: :string, required: true

    get 'Download an invoice' do
      tags 'Orders'
      produces 'application/pdf'
      security [{ api_key: [], bearer_auth: [] }, { api_key: [], order_token: [] }]
      description 'Streams the PDF to whoever owns the order.'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: false
      parameter name: 'x-spree-token', in: :header, type: :string, required: false

      response '200', 'the PDF (guest via order token)' do
        let(:order) { spree_orders(:placed).tap { |order| order.update!(customer: nil, email: 'guest@example.com') } }
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { order.token }
        let(:id) { invoice.prefixed_id }

        schema type: :string, format: :binary

        run_test! { |response| expect(response.body).to start_with('%PDF') }
      end

      response '200', 'the PDF' do
        let(:'x-spree-api-key') { api_key.token }
        let(:Authorization) { "Bearer #{jwt_token}" }
        let(:id) { invoice.prefixed_id }

        schema type: :string, format: :binary

        run_test! { |response| expect(response.body).to start_with('%PDF') }
      end
    end
  end

  path '/api/v3/store/orders/{order_id}/invoice_requests' do
    parameter name: :order_id, in: :path, type: :string, required: true

    get "List the order's invoice requests" do
      tags 'Orders'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }, { api_key: [], order_token: [] }]
      description 'The invoice requests made on the order, each `open` until an invoice answers it.'
      sdk_example 'order-invoice-requests/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: false
      parameter name: 'x-spree-token', in: :header, type: :string, required: false
      pagination_parameters

      response '200', 'invoice requests found (guest via order token)' do
        let(:order) { spree_orders(:placed).tap { |order| order.update!(customer: nil, email: 'guest@example.com') } }
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { order.token }
        let!(:invoice_request) { Spree::InvoiceRequest.create!(order: order, store: store, company_name: 'Acme GmbH', tax_id: 'DE123456789') }

        schema SwaggerSchemaHelpers.paginated('InvoiceRequest')

        run_test! do |response|
          expect(JSON.parse(response.body)['data'].pluck('id')).to eq([invoice_request.prefixed_id])
        end
      end

      response '200', 'invoice requests found' do
        let(:'x-spree-api-key') { api_key.token }
        let(:Authorization) { "Bearer #{jwt_token}" }
        let!(:invoice_request) { Spree::InvoiceRequest.create!(order: order, store: store, company_name: 'Acme GmbH', tax_id: 'DE123456789') }

        schema SwaggerSchemaHelpers.paginated('InvoiceRequest')

        run_test! do |response|
          expect(JSON.parse(response.body)['data'].pluck('id')).to eq([invoice_request.prefixed_id])
        end
      end
    end

    post 'Request an invoice' do
      tags 'Orders'
      consumes 'application/json'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }, { api_key: [], order_token: [] }]
      description <<~DESC
        Asks for an invoice on an order bought as a private buyer, within the store's request window and while the
        order has no invoice. Whoever issues the order's invoices is told through the `order.invoice_requested`
        event. Accessible via JWT or the order token header for guests.
      DESC
      sdk_example 'order-invoice-requests/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: false
      parameter name: 'x-spree-token', in: :header, type: :string, required: false
      request_body_for

      response '201', 'request recorded (guest via order token)' do
        let(:requesting_order) { spree_orders(:other_placed).tap { |order| order.update!(customer: nil, email: 'guest@example.com') } }
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { requesting_order.token }
        let(:order_id) { requesting_order.prefixed_id }
        let(:body) { { company_name: 'Acme GmbH', tax_id: 'DE123456789' } }

        schema '$ref' => '#/components/schemas/InvoiceRequest'

        run_test! do |response|
          expect(JSON.parse(response.body)).to include('status' => 'open', 'company_name' => 'Acme GmbH')
        end
      end

      response '201', 'request recorded' do
        let(:'x-spree-api-key') { api_key.token }
        let(:Authorization) { "Bearer #{jwt_token}" }
        let(:requesting_order) { spree_orders(:other_placed).tap { |order| order.update!(customer: user) } }
        let(:order_id) { requesting_order.prefixed_id }
        let(:body) { { company_name: 'Acme GmbH', tax_id: 'DE123456789' } }

        schema '$ref' => '#/components/schemas/InvoiceRequest'

        run_test! do |response|
          expect(JSON.parse(response.body)).to include('status' => 'open', 'company_name' => 'Acme GmbH')
        end
      end

      response '422', 'the order already has an invoice' do
        let(:'x-spree-api-key') { api_key.token }
        let(:Authorization) { "Bearer #{jwt_token}" }
        let(:body) { { company_name: 'Acme GmbH' } }

        before { order.update_columns(status: 'placed') }

        run_test!
      end
    end
  end

  path '/api/v3/store/orders/{order_id}/documents' do
    parameter name: :order_id, in: :path, type: :string, required: true

    get "List the order's documents" do
      tags 'Orders'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }, { api_key: [], order_token: [] }]
      description 'Documents the merchant made visible on the order, and those the customer added.'
      sdk_example 'order-documents/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: false
      parameter name: 'x-spree-token', in: :header, type: :string, required: false
      pagination_parameters
      filter_parameters_for

      response '200', 'visible documents only (guest via order token)' do
        let(:order) { spree_orders(:placed).tap { |order| order.update!(customer: nil, email: 'guest@example.com') } }
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { order.token }
        let!(:visible) { create_document(customer_visible: true) }

        schema SwaggerSchemaHelpers.paginated('OrderDocument')

        run_test! do |response|
          expect(JSON.parse(response.body)['data'].pluck('id')).to eq([visible.prefixed_id])
        end
      end

      response '200', 'visible documents only' do
        let(:'x-spree-api-key') { api_key.token }
        let(:Authorization) { "Bearer #{jwt_token}" }
        let!(:visible) { create_document(customer_visible: true) }
        let!(:internal) { create_document }

        schema SwaggerSchemaHelpers.paginated('OrderDocument')

        run_test! do |response|
          expect(JSON.parse(response.body)['data'].pluck('id')).to eq([visible.prefixed_id])
        end
      end
    end

    post 'Add a document to the order' do
      tags 'Orders'
      consumes 'application/json'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }, { api_key: [], order_token: [] }]
      description "The customer's own paperwork — a purchase order, a tax form. Always visible to them, flagged as theirs for the merchant."
      sdk_example 'order-documents/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: false
      parameter name: 'x-spree-token', in: :header, type: :string, required: false
      request_body_for

      response '201', 'document added (guest via order token)' do
        let(:order) { spree_orders(:placed).tap { |order| order.update!(customer: nil, email: 'guest@example.com') } }
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { order.token }
        let(:blob) do
          ActiveStorage::Blob.create_and_upload!(io: StringIO.new("%PDF-1.4\n%%EOF\n"), filename: 'po.pdf',
                                                 content_type: 'application/pdf', service_name: Spree.private_storage_service_name)
        end
        let(:body) { { label: 'Purchase order 4471', file_signed_id: blob.signed_id } }

        schema '$ref' => '#/components/schemas/OrderDocument'

        run_test! do |response|
          expect(JSON.parse(response.body)).to include('label' => 'Purchase order 4471', 'uploaded_by_customer' => true)
        end
      end

      response '201', 'document added' do
        let(:'x-spree-api-key') { api_key.token }
        let(:Authorization) { "Bearer #{jwt_token}" }
        let(:blob) do
          ActiveStorage::Blob.create_and_upload!(io: StringIO.new("%PDF-1.4\n%%EOF\n"), filename: 'po.pdf',
                                                 content_type: 'application/pdf', service_name: Spree.private_storage_service_name)
        end
        let(:body) { { label: 'Purchase order 4471', file_signed_id: blob.signed_id } }

        schema '$ref' => '#/components/schemas/OrderDocument'

        run_test! do |response|
          expect(JSON.parse(response.body)).to include('label' => 'Purchase order 4471', 'uploaded_by_customer' => true)
        end
      end
    end
  end

  path '/api/v3/store/orders/{order_id}/documents/{id}/download' do
    parameter name: :order_id, in: :path, type: :string, required: true
    parameter name: :id, in: :path, type: :string, required: true

    get 'Download an order document' do
      tags 'Orders'
      produces 'application/octet-stream'
      security [{ api_key: [], bearer_auth: [] }, { api_key: [], order_token: [] }]
      description 'Streams a document visible to the customer, or one they added, to whoever owns the order. ' \
                  "This is the document's `download_url`."

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: false
      parameter name: 'x-spree-token', in: :header, type: :string, required: false

      response '200', 'the file (guest via order token)' do
        let(:order) { spree_orders(:placed).tap { |order| order.update!(customer: nil, email: 'guest@example.com') } }
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { order.token }
        let(:id) { create_document(customer_visible: true).prefixed_id }

        schema type: :string, format: :binary

        run_test! { |response| expect(response.body).to start_with('%PDF') }
      end

      response '200', 'the file' do
        let(:'x-spree-api-key') { api_key.token }
        let(:Authorization) { "Bearer #{jwt_token}" }
        let(:id) { create_document(customer_visible: true).prefixed_id }

        schema type: :string, format: :binary

        run_test! { |response| expect(response.body).to start_with('%PDF') }
      end

      response '404', 'a document the customer cannot see' do
        let(:'x-spree-api-key') { api_key.token }
        let(:Authorization) { "Bearer #{jwt_token}" }
        let(:id) { create_document.prefixed_id }

        run_test!
      end
    end
  end

  path '/api/v3/store/orders/{order_id}/documents/upload' do
    parameter name: :order_id, in: :path, type: :string, required: true

    post 'Prepare a document upload' do
      tags 'Orders'
      consumes 'application/json'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }, { api_key: [], order_token: [] }]
      description <<~DESC
        Prepares a private upload for a document the customer adds to their order. Send the file's metadata,
        `PUT` the bytes to `upload.url` with exactly `upload.headers`, then create the document with the
        returned `signed_id`. Returns 422 when the declared size or type is not accepted.
      DESC

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: false
      parameter name: 'x-spree-token', in: :header, type: :string, required: false
      request_body_for

      response '201', 'upload target created (guest via order token)' do
        let(:order) { spree_orders(:placed).tap { |order| order.update!(customer: nil, email: 'guest@example.com') } }
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { order.token }
        let(:body) { { filename: 'po.pdf', content_type: 'application/pdf', byte_size: 48_210, checksum: Digest::MD5.base64digest('po') } }

        schema SwaggerSchemaHelpers.ref('FileUpload')

        run_test! { |response| expect(JSON.parse(response.body)['visibility']).to eq('private') }
      end

      response '201', 'upload target created' do
        let(:'x-spree-api-key') { api_key.token }
        let(:Authorization) { "Bearer #{jwt_token}" }
        let(:body) { { filename: 'po.pdf', content_type: 'application/pdf', byte_size: 48_210, checksum: Digest::MD5.base64digest('po') } }

        schema SwaggerSchemaHelpers.ref('FileUpload')

        run_test! { |response| expect(JSON.parse(response.body)['visibility']).to eq('private') }
      end

      response '422', 'a file type documents do not accept' do
        let(:'x-spree-api-key') { api_key.token }
        let(:Authorization) { "Bearer #{jwt_token}" }
        let(:body) { { filename: 'run.sh', content_type: 'application/x-sh', byte_size: 100, checksum: Digest::MD5.base64digest('x') } }

        run_test!
      end
    end
  end
end
