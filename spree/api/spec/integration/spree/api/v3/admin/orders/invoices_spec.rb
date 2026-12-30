# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Admin Order Invoices API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  use_record_fixtures

  include_context 'API v3 Admin'

  let(:Authorization) { "Bearer #{admin_jwt_token}" }
  let(:'x-spree-api-key') { secret_api_key.plaintext_token }
  let!(:entity) do
    Spree::BusinessEntity.create!(
      name: 'Acme Trading GmbH',
      registration_number: 'HRB 123456',
      address: Spree::Address.new(address1: '1 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
      store: store
    )
  end
  let(:order) { spree_orders(:placed).tap { |order| order.update!(number: 'R123456789') } }
  let(:order_id) { order.prefixed_id }
  let(:pdf) do
    ActiveStorage::Blob.create_and_upload!(
      io: StringIO.new("%PDF-1.4\n%%EOF\n"), filename: 'FV-2026-11-42.pdf', content_type: 'application/pdf',
      service_name: Spree.private_storage_service_name
    )
  end

  def create_invoice(**attributes)
    Spree::Invoice.create!(
      order: order, issuer: entity, store: store, kind: 'invoice', source: 'uploaded', number: 'INV-2026-0001',
      issued_on: Date.current, currency: 'USD', total: 100, net_total: 81.30, tax_total: 18.70,
      file: { io: StringIO.new("%PDF-1.4\n%invoice\n%%EOF\n"), filename: 'invoice.pdf', content_type: 'application/pdf' },
      **attributes
    )
  end

  path '/api/v3/admin/orders/{order_id}/invoices' do
    parameter name: :order_id, in: :path, type: :string, required: true

    get "List an order's invoices" do
      tags 'Invoices'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      admin_scope :read, :orders
      admin_sdk_example 'order-invoices/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      pagination_parameters
      filter_parameters_for

      response '200', 'invoices found' do
        let!(:invoice) { create_invoice }

        schema SwaggerSchemaHelpers.paginated('Invoice')

        run_test! do |response|
          expect(JSON.parse(response.body)['data'].pluck('id')).to eq([invoice.prefixed_id])
        end
      end
    end

    post 'Upload an invoice' do
      tags 'Invoices'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Records an invoice, receipt or credit note issued in another system — an ERP, an accounting tool, a
        national e-invoicing platform. Upload the PDF with `files.upload()` (`visibility: 'private'`) first and
        send its `signed_id` with the document's kind and number. The dates and totals default from the order. The
        issuer is the order's seller of record: the seller for a seller's order, otherwise the business entity of
        the order's market. An invoice of kind `invoice` fulfils the buyer's open invoice request. Invoices are
        never edited; correct one with a credit note, which never gives back more than is left to credit of the
        invoice or receipt it corrects. A draft order takes no new documents: an upload to one is refused until it
        is placed.
      DESC
      admin_scope :write, :orders
      admin_sdk_example 'order-invoices/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '201', 'invoice uploaded' do
        let(:body) do
          { kind: 'invoice', number: 'FV/2026/11/42', issued_on: '2026-11-01', total: order.total.to_s, file_signed_id: pdf.signed_id }
        end

        schema '$ref' => '#/components/schemas/Invoice'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data).to include('number' => 'FV/2026/11/42', 'source' => 'uploaded', 'order_id' => order.prefixed_id)
          expect(order.invoices.count).to eq(1)
        end
      end

      response '201', 'invoice uploaded with only its file, kind and number' do
        let(:body) { { kind: 'invoice', number: 'FV/2026/11/43', file_signed_id: pdf.signed_id } }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data).to include('issued_on' => Date.current.iso8601, 'issuer_type' => 'business_entity')
          expect(data['total'].to_d).to eq(order.total)
        end
      end

      response '422', 'number already used by this issuer' do
        before { create_invoice(number: 'FV/2026/11/42') }

        let(:body) do
          { kind: 'invoice', number: 'FV/2026/11/42', issued_on: '2026-11-01', total: '10.00', file_signed_id: pdf.signed_id }
        end

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end

      response '422', 'order is still a draft' do
        let(:order) { spree_orders(:draft) }
        let(:body) { { kind: 'invoice', number: 'FV/2026/11/44', file_signed_id: pdf.signed_id } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test! do |response|
          expect(JSON.parse(response.body)['error']['message']).to eq('Only a placed order can have invoices, receipts or credit notes.')
          expect(order.invoices.count).to eq(0)
        end
      end

      response '422', "credit note pointing at another order's invoice" do
        let(:body) do
          { kind: 'credit_note', number: 'CN/1', issued_on: '2026-11-01', total: '-5.00', file_signed_id: pdf.signed_id,
            original_invoice_id: create_invoice(order: spree_orders(:other_placed)).prefixed_id }
        end

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end

      response '422', 'credit note giving back more than is left of its original' do
        let(:receipt) { create_invoice(kind: 'receipt', total: 100, net_total: 100, tax_total: 0) }
        let(:body) do
          { kind: 'credit_note', number: 'CN/1', issued_on: '2026-11-01', total: '-500.00', file_signed_id: pdf.signed_id,
            original_invoice_id: receipt.prefixed_id }
        end

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test! do |response|
          expect(JSON.parse(response.body).dig('error', 'details', 'total')).to be_present
          expect(order.invoices.where(kind: 'credit_note')).to be_empty
        end
      end
    end
  end

  path '/api/v3/admin/orders/{order_id}/invoices/generate' do
    parameter name: :order_id, in: :path, type: :string, required: true

    post 'Generate an invoice' do
      tags 'Invoices'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Issues an invoice, a receipt or a credit note from the order: numbered from the business entity's own
        gapless series, with a PDF Spree renders. Without a `kind` it is an invoice for a business buyer or an
        open invoice request, otherwise a receipt. An invoice replaces the order's receipt; a credit note corrects
        the order's invoice for `amount`. Only for orders the store itself invoices: a seller who is merchant of
        record uploads their own.
      DESC
      admin_scope :write, :orders
      admin_sdk_example 'order-invoices/generate'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '201', 'invoice generated' do
        let(:body) { { kind: 'invoice' } }

        schema '$ref' => '#/components/schemas/Invoice'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data).to include('kind' => 'invoice', 'source' => 'generated', 'number' => "INV-#{Date.current.year}-0001",
                                  'issuer_id' => store.default_business_entity.prefixed_id)
          expect(data['total'].to_d).to eq(order.total)
          expect(order.invoices.first.file.download).to start_with('%PDF-')
        end
      end

      response '422', 'order already has an invoice' do
        before { create_invoice }

        let(:body) { { kind: 'invoice' } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end
end
