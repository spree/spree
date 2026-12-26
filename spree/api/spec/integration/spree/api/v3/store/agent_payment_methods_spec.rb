# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Agent Payment Methods API', type: :request, swagger_doc: 'api-reference/store.yaml' do
  use_record_fixtures

  include_context 'API v3 Store'

  let(:'x-spree-api-key') { api_key.token }

  path '/api/v3/store/agent_payment_methods' do
    get 'List payment methods for AI agents' do
      tags 'Carts'
      produces 'application/json'
      security [api_key: []]
      description <<~DESC
        The payment methods a shopper's AI agent can pay with, each with the payment handlers it offers in agent_payment_handlers.
        It needs no cart, so a store can list its handlers in its agent profile. A cart lists the handlers that apply to it on its own payment methods.
      DESC

      sdk_example 'agent-payment-methods/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true

      response '200', 'payment methods found' do
        before do
          Spree::Gateway::Bogus.create!(name: 'Card', store: store, agent_payments_enabled: true)
          allow_any_instance_of(Spree::Gateway::Bogus).to receive(:agent_payment_handlers).and_return(
            [Spree::AgentPayments::Handler.new(name: 'com.example.payments', id: 'example_pm_86Rf07xd4z', version: '2026-08-25',
                                               spec: 'https://example.com/ucp/handler', schema: 'https://example.com/ucp/handler.json',
                                               instruments: [{ type: 'card' }])]
          )
        end

        schema type: :object,
               properties: { data: { type: :array, items: { '$ref' => '#/components/schemas/PaymentMethod' } } },
               required: ['data']

        run_test! do |response|
          expect(JSON.parse(response.body)['data'].pluck('name')).to eq(['Card'])
        end
      end

      response '401', 'unauthorized' do
        let(:'x-spree-api-key') { 'invalid' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end
end
