# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Admin Customer Payment Sources API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  use_record_fixtures

  include_context 'API v3 Admin'

  let!(:customer) { spree_customers(:jane) }
  let!(:payment_method) { Spree::PaymentMethod::Check.create!(name: 'Check 1', store: store) }
  let!(:payment_source) do
    Spree::PaymentSource.create!(
      customer: customer,
      payment_method: payment_method,
      gateway_payment_profile_id: 'src_1'
    )
  end
  let(:Authorization) { "Bearer #{admin_jwt_token}" }

  path '/api/v3/admin/customers/{customer_id}/payment_sources' do
    let(:customer_id) { customer.prefixed_id }

    get 'List customer payment sources' do
      tags 'Customers'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description "Returns the customer's saved ways to pay other than cards, such as a PayPal or Klarna account. " \
                  'Saved cards are listed by `GET /admin/customers/:id/credit_cards`.'
      admin_scope :read, :customers

      admin_sdk_example 'customer-payment-sources/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :customer_id, in: :path, type: :string, required: true
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to expand (e.g., payment_method). Use dot notation for nested expand (max 4 levels).'
      parameter name: :fields, in: :query, type: :string, required: false,
                description: 'Comma-separated list of fields to include (e.g., type,display_name). id is always included.'
      filter_parameters_for

      response '200', 'payment sources found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        before do
          Spree::PaymentSource.create!(payment_method: payment_method, gateway_payment_profile_id: 'src_2')
          Spree::PaymentSource.create!(
            customer: customer,
            payment_method: Spree::PaymentMethod::Check.create!(name: "Check #{SecureRandom.hex(3)}",
                                                                store: Spree::Store.create!(name: "Other Store #{SecureRandom.hex(3)}",
                                                                                            code: "other-#{SecureRandom.hex(3)}",
                                                                                            url: "other#{SecureRandom.hex(3)}.example.com",
                                                                                            mail_from_address: 'no-reply@example.com',
                                                                                            default_currency: 'USD',
                                                                                            supported_currencies: 'USD,EUR,GBP'))
          )
        end

        run_test! do |response|
          ids = JSON.parse(response.body)['data'].pluck('id')
          # Neither another customer's source nor one saved in another store.
          expect(ids).to eq([payment_source.prefixed_id])
        end
      end
    end
  end

  path '/api/v3/admin/customers/{customer_id}/payment_sources/{id}' do
    let(:customer_id) { customer.prefixed_id }
    let(:id) { payment_source.prefixed_id }

    get 'Show a customer payment source' do
      tags 'Customers'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Returns a saved payment source by ID.'
      admin_scope :read, :customers

      admin_sdk_example 'customer-payment-sources/get'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :customer_id, in: :path, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to expand (e.g., payment_method). Use dot notation for nested expand (max 4 levels).'
      parameter name: :fields, in: :query, type: :string, required: false,
                description: 'Comma-separated list of fields to include (e.g., type,display_name). id is always included.'

      response '200', 'payment source found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to eq(payment_source.prefixed_id)
          expect(data['payment_method_id']).to eq(payment_method.prefixed_id)
        end
      end

      response '200', 'payment source with its payment method' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:expand) { 'payment_method' }

        run_test! do |response|
          expect(JSON.parse(response.body)['payment_method']).to include('id' => payment_method.prefixed_id, 'name' => payment_method.name)
        end
      end

      response '404', "another customer's payment source" do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { Spree::PaymentSource.create!(payment_method: payment_method, gateway_payment_profile_id: 'src_2').prefixed_id }

        run_test!
      end
    end

    delete 'Delete a customer payment source' do
      tags 'Customers'
      security [api_key: [], bearer_auth: []]
      description "Removes a saved payment source from the customer's saved payment methods. " \
                  'Payments already made with it keep it; payments on orders not yet placed are invalidated or voided.'
      admin_scope :write, :customers

      admin_sdk_example 'customer-payment-sources/delete'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :customer_id, in: :path, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true

      response '204', 'payment source removed' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let!(:placed_payment) do
          Spree::Payment.create!(
            source: payment_source, payment_method: payment_method, status: 'completed', amount: 45.75, order: spree_orders(:placed)
          )
        end

        run_test! do
          payment_source.reload
          expect(payment_source.customer).to be_nil
          expect(placed_payment.reload.source).to eq(payment_source)
          expect(placed_payment.status).to eq('completed')
        end
      end

      response '404', "another customer's payment source" do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { Spree::PaymentSource.create!(payment_method: payment_method, gateway_payment_profile_id: 'src_2').prefixed_id }

        run_test!
      end
    end
  end
end
