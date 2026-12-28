# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Admin Customer Activities API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  use_record_fixtures

  include_context 'API v3 Admin'

  let(:customer) { spree_customers(:jane) }
  let(:Authorization) { "Bearer #{admin_jwt_token}" }
  let(:'x-spree-api-key') { secret_api_key.plaintext_token }
  let(:customer_id) { customer.prefixed_id }

  path '/api/v3/admin/customers/{customer_id}/activities' do
    get 'List customer activities' do
      tags 'Customers'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Lists the customer’s timeline, newest first: when they were created, the orders they placed or canceled, ' \
                  'store credit issued to them, and the comments staff left on them. Emails sent to them are not recorded. ' \
                  'Store credit entries need `read_store_credits` and gift card entries `read_gift_cards`; without them ' \
                  'those entries are left out.'
      admin_scope :read, :customers

      admin_sdk_example 'customer-activities/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :customer_id, in: :path, type: :string, required: true, description: 'Customer prefixed ID'
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to expand (e.g., actor).'
      filter_parameters_for

      response '200', 'customer activities listed' do
        let(:expand) { 'actor' }

        before do
          Spree::Activity.create!(
            subject: customer,
            kind: 'user.created',
            category: 'customer',
            body: nil,
            created_at: 2.hours.ago
          )
          Spree::Activity.create!(
            subject: customer,
            kind: 'order.placed',
            category: 'order',
            body: nil,
            created_at: 1.hour.ago,
            details: { 'order_id' => 'or_UkLWZg9DAJ', 'number' => 'R123456789', 'total' => '110.00', 'currency' => 'USD' }
          )
          Spree::Activity.create!(
            kind: 'comment',
            category: 'comments',
            subject: customer,
            actor: admin_user,
            body: 'Prefers calls after 5pm'
          )
        end

        run_test! do |response|
          data = JSON.parse(response.body)['data']
          expect(data.pluck('kind')).to eq(%w[comment order.placed user.created])
        end
      end
    end

    post 'Comment on a customer' do
      tags 'Customers'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Adds a staff comment to the customer’s timeline. Only its author can edit or delete it.'
      admin_scope :write, :customers

      admin_sdk_example 'customer-activities/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :customer_id, in: :path, type: :string, required: true, description: 'Customer prefixed ID'
      request_body_for

      response '201', 'comment added' do
        let(:body) { { body: 'Prefers calls after 5pm.' } }

        run_test! do |response|
          expect(JSON.parse(response.body)).to include('kind' => 'comment', 'subject_type' => 'customer')
        end
      end

      response '422', 'the comment is empty' do
        let(:body) { { body: '' } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/admin/customers/{customer_id}/activities/{id}' do
    parameter name: :customer_id, in: :path, type: :string, required: true, description: 'Customer prefixed ID'
    parameter name: :id, in: :path, type: :string, required: true, description: 'Customer activity prefixed ID'

    patch 'Edit a customer comment' do
      tags 'Customers'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Rewrites a comment its author wrote, within five minutes of posting it, and records when it was edited.'
      admin_scope :write, :customers

      admin_sdk_example 'customer-activities/update'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      let(:id) do
        Spree::Activity.create!(
          kind: 'comment',
          category: 'comments',
          body: 'Customer asked to hold the parcel until Monday.',
          subject: customer,
          actor: admin_user
        ).prefixed_id
      end

      response '200', 'comment edited' do
        let(:body) { { body: 'Prefers calls after 6pm.' } }

        run_test!
      end
    end

    delete 'Delete a customer comment' do
      tags 'Customers'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Deletes a comment its author wrote. Every other entry records something that happened and cannot be deleted.'
      admin_scope :write, :customers

      admin_sdk_example 'customer-activities/delete'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true

      response '204', 'comment deleted' do
        let(:id) do
          Spree::Activity.create!(
            kind: 'comment',
            category: 'comments',
            body: 'Customer asked to hold the parcel until Monday.',
            subject: customer,
            actor: admin_user
          ).prefixed_id
        end

        run_test!
      end
    end
  end
end
