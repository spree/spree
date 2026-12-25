# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Admin Agentic Shopping API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  include_context 'API v3 Admin'

  let(:Authorization) { "Bearer #{admin_jwt_token}" }
  let(:'x-spree-api-key') { secret_api_key.plaintext_token }

  path '/api/v3/admin/agentic_shopping' do
    get 'Get the agentic shopping guide' do
      tags 'Settings'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        What is left to do before shoppers' AI agents can browse the store and pay in it, step by
        step. Each step is `done`, `needs_action` or `optional`, and lists what is missing as
        requirement codes, each with a fallback message.

        To tell whether agents can find the store, Spree asks the storefront for its profile and
        its MCP address, and keeps the answer for five minutes. Pass `refresh=true` to ask again.

        `payment_methods` lists the methods the storefront offers, with everything the provider
        reports for AI agents. Turn agent payments on by updating the payment method's
        `agent_payments_enabled`, and check it with its test payment.

        The other steps are finished with the same API: update the storefront's URL, create a policy with a
        body, and add a delivery method shoppers can see. A storefront whose API key is not server-side
        needs a new key, which a person creates in the dashboard.
      DESC
      admin_scope :read, :settings
      agent_tool true
      agent_open_world

      admin_sdk_example 'agentic-shopping/get'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :refresh, in: :query, type: :boolean, required: false,
                description: 'Asks the storefront again instead of answering from the last check.'

      response '200', 'agentic shopping guide' do
        let(:refresh) { true }

        before do
          allow_any_instance_of(Spree::Store).to receive(:preferred_storefront_url).and_return('https://shop.example.com')
          Spree::Gateway::Bogus.create!(name: 'Card', store: store)
          allow(Spree::GuardedFetch).to receive(:get).and_return(Spree::GuardedFetch::Result.new(status: 404, body: ''))
        end

        schema '$ref' => '#/components/schemas/AgenticShoppingGuide'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['agent_address']).to eq('https://shop.example.com/mcp')
          expect(data['steps'].pluck('key')).to eq(%w[storefront shopper_information payment try_it])
          expect(data['steps'].first['requirements'].sole['code']).to eq('agent_routes_missing')
          expect(data['payment_methods'].sole).to include('name' => 'Card', 'type' => 'bogus', 'status' => 'needs_action')
        end
      end

      response '401', 'unauthorized' do
        let(:'x-spree-api-key') { 'invalid' }
        let(:Authorization) { '' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end

      response '403', 'missing scope' do
        let(:'x-spree-api-key') { create_api_key(name: 'Catalog sync', store: store, scopes: ['read_products']).plaintext_token }
        let(:Authorization) { '' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end
end
