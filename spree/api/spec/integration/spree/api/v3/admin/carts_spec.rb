# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Admin Carts API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  use_record_fixtures

  include_context 'API v3 Admin'

  let(:Authorization) { "Bearer #{admin_jwt_token}" }
  let(:'x-spree-api-key') { secret_api_key.plaintext_token }
  let!(:cart) do
    spree_carts(:filled).tap { |cart| cart.update!(email: 'buyer@example.com') }.tap do |cart|
      cart.update_columns(created_at: 3.days.ago, updated_at: 2.days.ago)
    end
  end

  path '/api/v3/admin/carts' do
    get 'List carts' do
      tags 'Orders'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Carts that never became an order, active and abandoned: who started each one, when it last
        changed, what it holds, and its `status`. A cart is `abandoned` once nothing has changed in it for
        the store's abandoned-cart window (24 hours unless the store changes it), the same rule and words
        as the reports' cart status; before that it is `active`. A completed cart is not listed here: read
        it through its order with `expand=cart`.

        Filter by status with `q[with_status][]=abandoned`. `email` and `name` are the buyer's: those given
        at checkout, or the signed-in customer's. A guest cart has neither until the buyer reaches that
        checkout step; add `q[contactable]=true` to leave those out, and `q[search]` to match an email.
        Carts are deleted after a while (30 days for guests and 90 for customers by default), so older
        carts are no longer listed.
      DESC
      admin_scope :read, :orders
      admin_sdk_example 'carts/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      pagination_parameters
      filter_parameters_for

      response '200', 'carts found' do
        before { Spree::Cart.where.not(id: cart.id).delete_all }

        run_test! do |response|
          data = JSON.parse(response.body)['data']
          expect(data.pluck('id')).to eq([cart.prefixed_id])
          expect(data.first).to include('email' => 'buyer@example.com', 'currency' => cart.currency, 'status' => 'abandoned')
        end
      end
    end
  end

  path '/api/v3/admin/carts/{id}' do
    parameter name: :id, in: :path, type: :string, required: true

    get 'Get a cart' do
      tags 'Orders'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        One open cart in full, for a page that shows it: its `status`, who it is for (`contact_email`,
        `contact_name`, `customer_id` and `accept_marketing`, each falling back to the signed-in customer's),
        its items with their SKU, price and total, its tax lines, discounts and fees, the totals, both addresses,
        the applied promotions and coupon code, its metadata, and its market, currency and locale. Expand
        `customer` and `channel` for those records. The cart `token`, the guest's credential, is never sent for an
        open cart. A completed cart answers 404: read it through its order with `expand=cart`.
      DESC
      admin_scope :read, :orders
      admin_sdk_example 'carts/get'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to expand: `customer`, `channel`.'

      response '200', 'cart found' do
        let(:id) { cart.prefixed_id }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data).to include('id' => cart.prefixed_id, 'status' => 'abandoned', 'contact_email' => 'buyer@example.com', 'token' => nil)
          expect(data['items'].size).to eq(1)
        end
      end

      response '404', 'a completed cart, read through its order instead' do
        let(:id) do
          Spree::Cart.create!(
            currency: 'USD',
            store: store
          ).tap { |cart| cart.update_columns(completed_at: 1.day.ago) }.prefixed_id
        end

        run_test!
      end
    end
  end
end
