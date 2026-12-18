# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Admin Storefront Webhook API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  include_context 'API v3 Admin'

  let(:Authorization) { "Bearer #{admin_jwt_token}" }
  let(:'x-spree-api-key') { secret_api_key.plaintext_token }

  before do
    allow(Resolv).to receive(:getaddresses).and_return(['93.184.216.34'])
    store.update!(preferred_storefront_url: 'https://shop.example.com')
  end

  path '/api/v3/admin/store/storefront_webhook' do
    get 'Get the storefront webhook' do
      tags 'Webhooks'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Reports whether the store's Next.js storefront receives webhooks, which
        it uses to refresh its caches when products, collections or store
        settings change. `url` is where the storefront receives them: the
        storefront URL with `/api/webhooks/spree` appended. `status` is
        `not_configured` while the store has no storefront URL, `not_connected`
        when no endpoint delivers there, `connected` when one does with every
        event in `subscriptions`, `incomplete` when one does but misses some of
        them, and `outdated` when the endpoint this API connected (named
        "Storefront") still delivers to a storefront URL the store no longer
        uses. `endpoint` is the endpoint at the storefront URL, or else the
        outdated one; `subscriptions` is what it receives once connected or
        updated.
      DESC
      admin_scope :read, :webhooks

      admin_sdk_example 'storefront-webhook/get'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'

      response '200', 'storefront webhook' do
        schema '$ref' => '#/components/schemas/StorefrontWebhook'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['url']).to eq('https://shop.example.com/api/webhooks/spree')
          expect(data['status']).to eq('not_connected')
        end
      end
    end

    post 'Connect the storefront webhook' do
      tags 'Webhooks'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Creates a webhook endpoint at the storefront's webhook URL, subscribed
        to the events the storefront refreshes its caches on. The endpoint's
        plaintext `secret_key` is returned **once**: set it as
        `SPREE_WEBHOOK_SECRET` in the storefront's environment, or the
        storefront refuses every delivery. When the status is `outdated`, the
        endpoint at the old storefront URL is deleted, and the new one also
        receives the events it received. Needs `read_products`,
        `read_collections` and `read_settings` as well, since the endpoint
        receives those records.
      DESC
      admin_scope :write, :webhooks
      agent_tool false, reason: "Answers with the endpoint's signing secret, which must not reach a model; " \
                                'webhook endpoints are withheld from agents.'

      admin_sdk_example 'storefront-webhook/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'

      response '201', 'storefront webhook connected — secret_key returned once' do
        schema '$ref' => '#/components/schemas/StorefrontWebhook'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['status']).to eq('connected')
          expect(data['endpoint']['secret_key']).to be_present
        end
      end

      response '422', 'no storefront URL, or already connected' do
        before { create(:webhook_endpoint, store: store, url: 'https://shop.example.com/api/webhooks/spree') }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end

    patch 'Update the storefront webhook' do
      tags 'Webhooks'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        When the status is `outdated`, points the endpoint at the old
        storefront URL to the current one; when it is `incomplete`, subscribes
        the endpoint at the storefront URL to the events it misses. The
        endpoint keeps its secret and its other events, so the storefront
        keeps verifying deliveries without a new `SPREE_WEBHOOK_SECRET`.
      DESC
      admin_scope :write, :webhooks
      agent_tool false, reason: 'Redirects where store records are sent; webhook endpoints are withheld from agents.'

      admin_sdk_example 'storefront-webhook/update'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'

      response '200', 'endpoint moved to the storefront URL' do
        before { create(:webhook_endpoint, store: store, name: 'Storefront', url: 'https://old.example.com/api/webhooks/spree') }

        schema '$ref' => '#/components/schemas/StorefrontWebhook'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['status']).to eq('connected')
          expect(data['endpoint']['url']).to eq('https://shop.example.com/api/webhooks/spree')
        end
      end

      response '422', 'nothing to update' do
        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end
end
