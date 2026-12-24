# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Admin Integration Logs API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  use_record_fixtures

  include_context 'API v3 Admin'

  let(:Authorization) { "Bearer #{admin_jwt_token}" }
  let(:'x-spree-api-key') { secret_api_key.plaintext_token }

  # OpenAPI examples are generated with a representative demo integration —
  # real types ship with provider gems (e.g. spree_avalara).
  let(:demo_integration_class) do
    Class.new(Spree::Integration) do
      def self.name = 'SpreeTaxService::Integration'
      def self.integration_name = 'Tax service'
      def self.call_log? = true
    end
  end
  let(:integration) { SpreeTaxService::Integration.create!(store: store) }

  before do
    stub_const('SpreeTaxService::Integration', demo_integration_class)
    Spree.integrations << 'SpreeTaxService::Integration'
  end

  after { Spree.integrations.delete('SpreeTaxService::Integration') }

  path '/api/v3/admin/integrations/{integration_id}/logs' do
    get 'List integration call logs' do
      tags 'Integrations'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        The calls an integration made to its service, newest first: what was
        called, the HTTP status (or the error when nothing answered) and how long
        it took. Fetch one call for its request and response bodies. Only
        integrations with
        `call_log: true` on `GET /integrations/types` record calls, and only while
        their own logging is switched on. Entries are kept for
        `Spree::Config.integration_log_retention_days` (30 by default).
      DESC
      admin_scope :read, :integrations

      admin_sdk_example 'integrations/logs/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :integration_id, in: :path, type: :string, required: true
      filter_parameters_for(scopes: {
        failed: 'true for calls the service refused (status 400 or above, or an error in its answer) ' \
                'or that nothing answered; false for the rest.'
      })

      response '200', 'call logs found' do
        let(:integration_id) { integration.prefixed_id }

        before do
          Spree::IntegrationLog.create!(
            integration: integration,
            operation: 'create_transaction',
            status: 201,
            request: { 'code' => 'R123456789' },
            response: { 'totalTax' => 8.88 },
            duration_ms: 120,
            created_at: 2.hours.ago
          )
          Spree::IntegrationLog.create!(
            integration: integration,
            operation: 'resolve_address',
            status: nil,
            response: nil,
            error: 'Faraday::TimeoutError',
            created_at: 1.hour.ago
          )
        end

        run_test! do |response|
          data = JSON.parse(response.body)['data']
          expect(data.pluck('operation')).to eq(%w[resolve_address create_transaction])
          expect(data.first).to include('status' => nil, 'error' => 'Faraday::TimeoutError')
          expect(data.last).to include('status' => 201)
          expect(data.last).not_to include('request', 'response')
        end
      end

      response '200', 'call logs filtered to failures' do
        let(:integration_id) { integration.prefixed_id }
        let(:q) { { failed: 'true' } }

        before do
          Spree::IntegrationLog.create!(
            operation: 'create_transaction',
            integration: integration,
            status: 201,
            created_at: 3.hours.ago
          )
          Spree::IntegrationLog.create!(
            operation: 'create_transaction',
            integration: integration,
            status: 400,
            created_at: 2.hours.ago
          )
          Spree::IntegrationLog.create!(
            operation: 'create_transaction',
            integration: integration,
            status: nil,
            error: 'Faraday::TimeoutError',
            created_at: 1.hour.ago
          )
        end

        run_test! do |response|
          expect(JSON.parse(response.body)['data'].pluck('status')).to eq([nil, 400])
        end
      end

      response '200', 'call logs filtered to successes' do
        let(:integration_id) { integration.prefixed_id }
        let(:q) { { failed: 'false' } }

        before do
          Spree::IntegrationLog.create!(
            operation: 'create_transaction',
            integration: integration,
            status: 201,
            created_at: 3.hours.ago
          )
          Spree::IntegrationLog.create!(
            operation: 'create_transaction',
            integration: integration,
            status: 400,
            created_at: 2.hours.ago
          )
          Spree::IntegrationLog.create!(
            operation: 'create_transaction',
            integration: integration,
            status: nil,
            error: 'Faraday::TimeoutError',
            created_at: 1.hour.ago
          )
        end

        run_test! do |response|
          expect(JSON.parse(response.body)['data'].pluck('status')).to eq([201])
        end
      end

      response '404', 'integration not found' do
        let(:integration_id) { 'int_unknown' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end

      response '401', 'unauthorized' do
        let(:'x-spree-api-key') { 'invalid' }
        let(:Authorization) { 'Bearer invalid' }
        let(:integration_id) { integration.prefixed_id }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/admin/integrations/{integration_id}/logs/{id}' do
    get 'Get an integration call log' do
      tags 'Integrations'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        One call an integration made to its service, with the request and response bodies it recorded.
        The bodies carry what the service was sent, such as an order's addresses, so they are included
        only for a caller who also holds the permission the integration names for them (`read_orders`
        unless the integration says otherwise).
      DESC
      admin_scope :read, :integrations

      admin_sdk_example 'integrations/logs/get'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :integration_id, in: :path, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true

      let(:integration_id) { integration.prefixed_id }

      response '200', 'call log found' do
        let(:log) do
          Spree::IntegrationLog.create!(integration: integration, operation: 'create_transaction', status: 201,
                                        request: { 'code' => 'R123456789' }, response: { 'totalTax' => 8.88 }, duration_ms: 120)
        end
        let(:id) { log.prefixed_id }

        run_test! do |response|
          body = JSON.parse(response.body)
          expect(body).to include('id' => log.prefixed_id, 'operation' => 'create_transaction', 'status' => 201)
          expect(body['request']).to eq('code' => 'R123456789')
          expect(body).to have_key('response')
        end
      end

      response '404', 'call log of another integration' do
        let(:other) do
          SpreeTaxService::Integration.create!(store: Spree::Store.create!(
            name: "Other Store #{SecureRandom.hex(3)}",
            code: "other-#{SecureRandom.hex(3)}",
            url: "other#{SecureRandom.hex(3)}.example.com",
            mail_from_address: 'no-reply@example.com',
            default_currency: 'USD',
            supported_currencies: 'USD,EUR,GBP'
          ))
        end
        let(:id) { Spree::IntegrationLog.create!(operation: 'create_transaction', integration: other).prefixed_id }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end
end
