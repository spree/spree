# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Seller Invoices API', type: :request, swagger_doc: 'api-reference/seller.yaml' do
  use_record_fixtures

  include_context 'API v3 Seller'

  # Invoices are a subject of the `orders` permission.
  let(:seller_role) { seller.default_user_role }

  let(:Authorization) { "Bearer #{seller_jwt_token}" }
  let(:'X-Spree-Seller-Id') { seller.prefixed_id }
  let!(:order) { spree_orders(:shipped).tap { |order| order.update!(seller: seller) } }
  let!(:invoice) { create_invoice }
  let!(:commission_invoice) do
    entity = Spree::BusinessEntity.create!(
      store: store, name: 'Acme Trading GmbH', registration_number: 'HRB 123456',
      address: Spree::Address.new(address1: '1 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118')
    )
    payout = Spree::SellerPayout.create!(currency: 'USD', amount: 20, provider: 'Spree::PayoutProvider::System', seller: seller, store: store)
    create_invoice(order: nil, seller_payout: payout, issuer: entity, number: 'COM-2026-0001')
  end
  let!(:other_sellers_invoice) do
    other_order = spree_orders(:other_shipped).tap { |order| order.update!(seller: spree_sellers(:newcomer)) }
    create_invoice(order: other_order, issuer: other_order.seller)
  end
  # Validation would refuse it: the seller issues the invoices of their own orders.
  let(:store_invoice) do
    Spree::Invoice.new(invoice_attributes.merge(issuer: store)).tap { |invoice| invoice.save!(validate: false) }
  end

  def invoice_attributes
    {
      order: order, issuer: seller, store: store, kind: 'invoice', source: 'uploaded', number: 'INV-2026-0001',
      issued_on: Date.current, currency: 'USD', total: 100, net_total: 81.30, tax_total: 18.70,
      file: { io: StringIO.new("%PDF-1.4\n%invoice\n%%EOF\n"), filename: 'invoice.pdf', content_type: 'application/pdf' }
    }
  end

  def create_invoice(**attributes)
    Spree::Invoice.create!(invoice_attributes.merge(attributes))
  end

  path '/api/v3/seller/invoices' do
    get 'List invoices' do
      tags 'Invoices'
      produces 'application/json'
      security [bearer_auth: []]
      description "Invoices on this seller's orders, issued in the seller's name, and the commission invoices the marketplace issued them."
      seller_sdk_example 'invoices/list'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true
      pagination_parameters
      filter_parameters_for

      response '200', 'invoices listed' do
        schema SwaggerSchemaHelpers.paginated('Invoice')

        run_test! do |response|
          ids = JSON.parse(response.body)['data'].pluck('id')
          expect(ids).to contain_exactly(invoice.prefixed_id, commission_invoice.prefixed_id)
        end
      end
    end
  end

  path '/api/v3/seller/invoices/{id}' do
    parameter name: :id, in: :path, type: :string, required: true

    get 'Get an invoice' do
      tags 'Invoices'
      produces 'application/json'
      security [bearer_auth: []]
      seller_sdk_example 'invoices/get'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true

      response '200', 'invoice found' do
        let(:id) { invoice.prefixed_id }

        schema '$ref' => '#/components/schemas/Invoice'

        run_test! do |response|
          expect(JSON.parse(response.body)['download_url']).to eq("/api/v3/seller/invoices/#{invoice.prefixed_id}/download")
        end
      end

      response '404', "another seller's invoice" do
        let(:id) { other_sellers_invoice.prefixed_id }

        run_test!
      end
    end

    delete 'Delete an invoice' do
      tags 'Invoices'
      security [bearer_auth: []]
      description "Only an unsent upload on one of the seller's own orders. Commission invoices are the marketplace's."
      seller_sdk_example 'invoices/delete'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true

      response '204', 'invoice deleted' do
        let(:id) { invoice.prefixed_id }

        run_test!
      end

      response '404', 'a commission invoice' do
        let(:id) { commission_invoice.prefixed_id }

        run_test!
      end

      response '404', 'an invoice the store issued on the seller\'s order' do
        let(:id) { store_invoice.prefixed_id }

        run_test!
      end
    end
  end

  path '/api/v3/seller/invoices/{id}/download' do
    parameter name: :id, in: :path, type: :string, required: true

    get 'Download an invoice' do
      tags 'Invoices'
      produces 'application/pdf'
      security [bearer_auth: []]
      seller_sdk_example 'invoices/download'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true

      response '200', 'the PDF' do
        let(:id) { commission_invoice.prefixed_id }

        schema type: :string, format: :binary

        run_test! { |response| expect(response.body).to start_with('%PDF') }
      end

      response '404', "another seller's invoice" do
        let(:id) { other_sellers_invoice.prefixed_id }

        run_test!
      end

      response '200', "the store's invoice on the seller's own order" do
        let(:id) { store_invoice.prefixed_id }

        run_test!
      end
    end
  end

  path '/api/v3/seller/invoices/{id}/resend' do
    parameter name: :id, in: :path, type: :string, required: true

    post 'Send an invoice again' do
      tags 'Invoices'
      produces 'application/json'
      security [bearer_auth: []]
      description "Emails an invoice the seller issued to the order's buyer again. Refused when it has no recipient or " \
                  'the store has turned off buyer emails; `can_be_resent` says which.'
      seller_sdk_example 'invoices/resend'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true

      response '202', 'sending' do
        let(:id) { invoice.prefixed_id }

        schema '$ref' => '#/components/schemas/Invoice'

        run_test!
      end

      response '404', "another seller's invoice" do
        let(:id) { other_sellers_invoice.prefixed_id }

        run_test!
      end
    end
  end
end
