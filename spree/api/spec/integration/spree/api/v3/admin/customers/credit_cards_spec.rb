# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Admin Customer Credit Cards API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  use_record_fixtures

  include_context 'API v3 Admin'

  let!(:customer) { spree_customers(:jane) }
  let!(:payment_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 1') }
  let!(:credit_card) do
    Spree::CreditCard.create!(
      name: 'Spree Commerce',
      number: '4111111111111111',
      month: 12,
      year: 1.year.from_now.year,
      verification_value: 123,
      cc_type: 'visa',
      customer: customer,
      payment_method: payment_method
    )
  end
  let(:Authorization) { "Bearer #{admin_jwt_token}" }

  path '/api/v3/admin/customers/{customer_id}/credit_cards' do
    let(:customer_id) { customer.prefixed_id }

    get 'List customer credit cards' do
      tags 'Customers'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Returns the customer\'s saved credit cards. Useful for off-session admin charges via `POST /admin/orders/:id/payments { source_id }`.'
      admin_scope :read, :customers

      admin_sdk_example 'customer-credit-cards/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :customer_id, in: :path, type: :string, required: true
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to expand (e.g., payment_method). Use dot notation for nested expand (max 4 levels).'
      parameter name: :fields, in: :query, type: :string, required: false,
                description: 'Comma-separated list of fields to include (e.g., brand,last4,month,year). id is always included.'
      filter_parameters_for

      response '200', 'credit cards found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data']).to be_an(Array)
        end
      end
    end
  end

  path '/api/v3/admin/customers/{customer_id}/credit_cards/{id}' do
    let(:customer_id) { customer.prefixed_id }
    let(:id) { credit_card.prefixed_id }

    get 'Show a customer credit card' do
      tags 'Customers'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Returns a saved credit card by ID.'
      admin_scope :read, :customers

      admin_sdk_example 'customer-credit-cards/get'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :customer_id, in: :path, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to expand (e.g., payment_method). Use dot notation for nested expand (max 4 levels).'
      parameter name: :fields, in: :query, type: :string, required: false,
                description: 'Comma-separated list of fields to include (e.g., brand,last4,month,year). id is always included.'

      response '200', 'credit card found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to eq(credit_card.prefixed_id)
        end
      end

      response '200', 'credit card with its payment method' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:expand) { 'payment_method' }

        run_test! do |response|
          expect(JSON.parse(response.body)['payment_method']).to include('id' => payment_method.prefixed_id, 'name' => payment_method.name)
        end
      end
    end

    delete 'Delete a customer credit card' do
      tags 'Customers'
      security [api_key: [], bearer_auth: []]
      description 'Deletes a saved credit card.'
      admin_scope :write, :customers

      admin_sdk_example 'customer-credit-cards/delete'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :customer_id, in: :path, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true

      response '204', 'credit card deleted' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        run_test!
      end
    end
  end
end
