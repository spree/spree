# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Admin Order Activities API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  use_record_fixtures

  include_context 'API v3 Admin'

  let!(:order) { spree_orders(:placed) }
  let(:Authorization) { "Bearer #{admin_jwt_token}" }
  let(:'x-spree-api-key') { secret_api_key.plaintext_token }
  let(:order_id) { order.prefixed_id }

  path '/api/v3/admin/orders/{order_id}/activities' do
    get 'List order activities' do
      tags 'Orders'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Lists the order’s timeline, newest first: its placement, payments, refunds, shipments, changes, returns, ' \
                  'exchanges and claims, the emails sent to the customer, and the comments staff left on it. ' \
                  'Recorded for orders placed since Spree 6.1.'
      admin_scope :read, :orders

      admin_sdk_example 'order-activities/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :order_id, in: :path, type: :string, required: true, description: 'Order prefixed ID'
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to expand (e.g., actor, order_change.actions.variant). ' \
                             'Use dot notation for nested expand (max 4 levels).'
      filter_parameters_for

      response '200', 'order activities listed' do
        let(:expand) { 'actor' }

        before do
          Spree::Activity.create!(
            subject: order,
            kind: 'order.placed',
            category: 'order',
            body: nil,
            details: { 'total' => '110.00', 'currency' => 'USD' },
            created_at: 1.hour.ago
          )
          Spree::Activity.create!(
            kind: 'comment',
            category: 'comments',
            body: 'Customer asked to hold the parcel until Monday.',
            subject: order,
            actor: admin_user
          )
        end

        run_test! do |response|
          data = JSON.parse(response.body)['data']
          expect(data.pluck('kind')).to eq(%w[comment order.placed])
          expect(data.first['actor']).to include('id' => admin_user.prefixed_id, 'type' => 'admin_user')
        end
      end
    end

    post 'Comment on an order' do
      tags 'Orders'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Adds a staff comment to the order’s timeline. Only its author can edit or delete it.'
      admin_scope :write, :orders

      admin_sdk_example 'order-activities/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :order_id, in: :path, type: :string, required: true, description: 'Order prefixed ID'
      request_body_for

      response '201', 'comment added' do
        let(:body) { { body: 'Customer asked to hold the parcel until Monday.' } }

        schema '$ref' => '#/components/schemas/Activity'

        run_test! do |response|
          activity = JSON.parse(response.body)
          expect(activity).to include('kind' => 'comment', 'category' => 'comments', 'actor_id' => admin_user.prefixed_id)
        end
      end

      response '422', 'the comment is empty' do
        let(:body) { { body: '' } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/admin/orders/{order_id}/activities/{id}' do
    patch 'Edit a comment' do
      tags 'Orders'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Rewrites a comment its author wrote, within five minutes of posting it, and records when it was edited. ' \
                  'Every other entry records something that happened and cannot be changed.'
      admin_scope :write, :orders

      admin_sdk_example 'order-activities/update'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :order_id, in: :path, type: :string, required: true, description: 'Order prefixed ID'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Order activity prefixed ID'
      request_body_for

      let(:id) do
        Spree::Activity.create!(
          kind: 'comment',
          category: 'comments',
          body: 'Customer asked to hold the parcel until Monday.',
          subject: order,
          actor: admin_user
        ).prefixed_id
      end

      response '200', 'comment edited' do
        let(:body) { { body: 'Customer asked to hold the parcel until Tuesday.' } }

        run_test! do |response|
          activity = JSON.parse(response.body)
          expect(activity['body']).to eq('Customer asked to hold the parcel until Tuesday.')
          expect(activity['edited_at']).to be_present
        end
      end

      response '403', 'a comment someone else wrote' do
        let(:id) do
          Spree::Activity.create!(
            kind: 'comment',
            category: 'comments',
            body: 'Customer asked to hold the parcel until Monday.',
            subject: order,
            actor: spree_admin_users(:admin)
          ).prefixed_id
        end
        let(:body) { { body: 'Rewritten' } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end

      response '422', 'the comment is empty' do
        let(:body) { { body: '' } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end

    delete 'Delete a comment' do
      tags 'Orders'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Deletes a comment its author wrote. Every other entry records something that happened and cannot be deleted.'
      admin_scope :write, :orders

      admin_sdk_example 'order-activities/delete'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :order_id, in: :path, type: :string, required: true, description: 'Order prefixed ID'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Order activity prefixed ID'

      response '204', 'comment deleted' do
        let(:id) do
          Spree::Activity.create!(
            kind: 'comment',
            category: 'comments',
            body: 'Customer asked to hold the parcel until Monday.',
            subject: order,
            actor: admin_user
          ).prefixed_id
        end

        run_test!
      end

      response '403', 'a comment someone else wrote' do
        let(:id) do
          Spree::Activity.create!(
            kind: 'comment',
            category: 'comments',
            body: 'Customer asked to hold the parcel until Monday.',
            subject: order,
            actor: spree_admin_users(:admin)
          ).prefixed_id
        end

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end

      response '422', 'not a comment' do
        let(:id) { Spree::Activity.create!(subject: order, kind: 'order.placed', category: 'order', body: nil).prefixed_id }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end
end
