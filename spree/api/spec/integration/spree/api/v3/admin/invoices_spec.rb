# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Admin Invoices API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  use_record_fixtures

  include_context 'API v3 Admin'

  let(:Authorization) { "Bearer #{admin_jwt_token}" }
  let(:'x-spree-api-key') { secret_api_key.plaintext_token }
  let(:order) { spree_orders(:placed).tap { |order| order.update!(number: 'R123456789') } }
  let(:entity) { create_business_entity(store) }
  let!(:invoice) { create_invoice(number: 'FV/2026/11/1') }

  def create_business_entity(store)
    Spree::BusinessEntity.create!(
      store: store, name: 'Acme Trading GmbH', registration_number: 'HRB 123456',
      address: Spree::Address.new(address1: '1 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118')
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

  path '/api/v3/admin/invoices' do
    get 'List invoices' do
      tags 'Invoices'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Every invoice, receipt and credit note in the store, uploaded or generated, across orders and
        seller payouts — the list an accountant exports. Create one under the order or seller payout it
        belongs to.

        Commission invoices on seller payouts are listed only for callers who may also read payouts
        (`read_payouts` for an API key). Without it the list holds order documents only.
      DESC
      admin_scope :read, :orders
      admin_sdk_example 'invoices/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to expand: `order`, `uploaded_by`.'
      pagination_parameters
      filter_parameters_for

      response '200', 'invoices found' do
        schema SwaggerSchemaHelpers.paginated('Invoice')

        run_test! do |response|
          data = JSON.parse(response.body)['data']
          expect(data.pluck('id')).to eq([invoice.prefixed_id])
          expect(data.first).to include('kind' => 'invoice', 'number' => 'FV/2026/11/1', 'issuer_type' => 'business_entity', 'source' => 'uploaded')
        end
      end
    end
  end

  path '/api/v3/admin/invoices/{id}' do
    parameter name: :id, in: :path, type: :string, required: true

    get 'Get an invoice' do
      tags 'Invoices'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      admin_scope :read, :orders
      admin_sdk_example 'invoices/get'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true

      response '200', 'invoice found' do
        let(:id) { invoice.prefixed_id }

        schema '$ref' => '#/components/schemas/Invoice'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['download_url']).to eq("/api/v3/admin/invoices/#{invoice.prefixed_id}/download")
          expect(data['can_be_deleted']).to be(true)
        end
      end

      response '404', "another store's invoice" do
        let(:other_store) { spree_stores(:other) }
        let(:other_order) { Spree::Order.create!(store: other_store, email: 'elsewhere@example.com', status: 'placed', completed_at: Time.current) }
        let(:id) { create_invoice(order: other_order, store: other_store, issuer: create_business_entity(other_store)).prefixed_id }

        run_test!
      end
    end

    patch 'Record what an integration knows about an invoice' do
      tags 'Invoices'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'An issued invoice never changes. This records only what an invoicing or e-invoicing integration ' \
                  'learns about it afterwards: its id in that system, such as a KSeF number or an SDI id, under ' \
                  '`external_references`, and anything else in `metadata`. Address the invoice by that id afterwards ' \
                  'as `external:<system>:<id>`.'
      admin_scope :write, :orders
      admin_sdk_example 'invoices/update'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '200', 'invoice updated' do
        let(:id) { invoice.prefixed_id }
        let(:body) { { external_references: { ksef: '5252344078-20261203-0A1B2C3D4E5F-6A' }, metadata: { ksef_status: 'accepted' } } }

        schema '$ref' => '#/components/schemas/Invoice'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['external_references']).to eq('ksef' => '5252344078-20261203-0A1B2C3D4E5F-6A')
          expect(data['metadata']).to include('ksef_status' => 'accepted')
          expect(Spree::Invoice.with_external_id('ksef', '5252344078-20261203-0A1B2C3D4E5F-6A')).to contain_exactly(invoice)
        end
      end
    end

    delete 'Delete an invoice' do
      tags 'Invoices'
      security [api_key: [], bearer_auth: []]
      description 'Only an uploaded invoice that has not been sent to the buyer can be deleted. ' \
                  'A sent or generated invoice is corrected with a credit note.'
      admin_scope :write, :orders
      admin_sdk_example 'invoices/delete'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true

      response '204', 'invoice deleted' do
        let(:id) { invoice.prefixed_id }

        run_test! { expect(Spree::Invoice.exists?(invoice.id)).to be(false) }
      end

      response '422', 'invoice already sent' do
        let(:id) { create_invoice(sent_at: 1.hour.ago).prefixed_id }

        run_test!
      end
    end
  end

  path '/api/v3/admin/invoices/{id}/download' do
    parameter name: :id, in: :path, type: :string, required: true

    get 'Download an invoice' do
      tags 'Invoices'
      produces 'application/pdf'
      security [api_key: [], bearer_auth: []]
      description 'Streams the PDF. Served through the API, never a storage link, so these credentials protect it.'
      admin_scope :read, :orders
      admin_sdk_example 'invoices/download'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true

      response '200', 'the PDF' do
        let(:id) { invoice.prefixed_id }

        schema type: :string, format: :binary

        run_test! do |response|
          expect(response.body).to start_with('%PDF')
          expect(response.headers['Content-Disposition']).to include('attachment')
        end
      end
    end
  end

  path '/api/v3/admin/invoices/{id}/resend' do
    parameter name: :id, in: :path, type: :string, required: true

    post 'Send an invoice again' do
      tags 'Invoices'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description "Emails the invoice to the order's buyer, or a commission invoice to the seller, " \
                  "whatever the store's automatic invoice email setting says. Refused when the invoice has no " \
                  "recipient or the store has turned off that audience's transactional emails; `can_be_resent` says which."
      admin_scope :write, :orders
      admin_sdk_example 'invoices/resend'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true

      response '202', 'sending' do
        let(:id) { invoice.prefixed_id }

        schema '$ref' => '#/components/schemas/Invoice'

        run_test!
      end

      response '422', 'nobody would receive it' do
        let(:id) { invoice.prefixed_id }

        before { allow_any_instance_of(Spree::Store).to receive(:prefers_send_consumer_transactional_emails?).and_return(false) }

        run_test!
      end
    end
  end
end
