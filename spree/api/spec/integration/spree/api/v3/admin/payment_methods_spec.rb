# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Admin Payment Methods API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  include_context 'API v3 Admin'

  let!(:payment_method) { Spree::PaymentMethod::Check.create!(name: 'Check 1') }
  let(:Authorization) { "Bearer #{admin_jwt_token}" }

  path '/api/v3/admin/payment_methods' do
    get 'List payment methods' do
      tags 'Payment Methods'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Returns the store\'s configured payment methods. Use `source_required: true` to know which methods need a saved source. ' \
                  'Pass `expand=rules` to include each method\'s rules.'
      admin_scope :read, :settings

      admin_sdk_example 'payment-methods/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to expand. Use dot notation for nested expand (max 4 levels).'
      parameter name: :fields, in: :query, type: :string, required: false,
                description: 'Comma-separated list of fields to include (e.g., name,type,active). id is always included.'
      filter_parameters_for

      response '200', 'payment methods found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data']).to be_an(Array)
        end
      end
    end
    post 'Create a payment method' do
      tags 'Payment Methods'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Adds a payment method to the store. `type` is a shorthand from the
        payment method types endpoint, and `preferences` takes the values its
        preference schema declares (gateway credentials among them).
      DESC
      admin_scope :write, :settings

      admin_sdk_example 'payment-methods/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '201', 'payment method created' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) do
          {
            type: 'check',
            name: 'Bank transfer',
            description: 'Pay by bank transfer within 14 days.',
            active: true,
            storefront_visible: true,
            capture_method: 'manual'
          }
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['type']).to eq('check')
          expect(data['name']).to eq('Bank transfer')
        end
      end

      response '422', 'unknown payment method type' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { { type: 'not_a_provider', name: 'Mystery' } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/admin/payment_methods/types' do
    get 'List available payment provider types' do
      tags 'Payment Methods'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Returns every registered payment provider with the JSON Schema of its `preferences`. ' \
                  '`installed_count` is how many payment methods of that provider the store already has; ' \
                  'a store may run several, one per provider account, each scoped with rules. ' \
                  '`installed` is deprecated: use `installed_count`. Removed in 6.6.'
      admin_scope :read, :settings

      admin_sdk_example 'payment-methods/types'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true

      response '200', 'provider types found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        before do
          # Install StoreCredit in the store so the entry is marked installed.
          # (Check is also installed via the let!(:payment_method), but other
          # tests in this file delete it, so it's order-dependent.)
          store.payment_methods.create!(type: 'Spree::PaymentMethod::StoreCredit', name: 'Store Credit')
        end

        schema SwaggerSchemaHelpers.list(SwaggerSchemaHelpers.ref('PaymentMethodType'))

        run_test! do |response|
          data = JSON.parse(response.body)['data']
          expect(data).to be_an(Array)
          expect(data).to all(include('type', 'label'))
          installed = data.to_h { |entry| [entry['type'], entry['installed_count']] }
          expect(installed).to include('store_credit' => 1, 'bogus' => 0)
        end
      end
    end
  end

  path '/api/v3/admin/payment_methods/{id}' do
    let(:id) { payment_method.prefixed_id }

    get 'Show a payment method' do
      tags 'Payment Methods'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Returns a payment method by ID. Pass `expand=rules` to include its rules, and ' \
                  "`expand=agent_payment_requirements` for what its provider still needs before shoppers' AI agents can pay with it."
      admin_scope :read, :settings

      admin_sdk_example 'payment-methods/get'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to expand. Use dot notation for nested expand (max 4 levels).'
      parameter name: :fields, in: :query, type: :string, required: false,
                description: 'Comma-separated list of fields to include (e.g., name,type,active). id is always included.'

      response '200', 'payment method found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to eq(payment_method.prefixed_id)
        end
      end
    end

    patch 'Update a payment method' do
      tags 'Payment Methods'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Updates a payment method. Its `type` is fixed once created. ' \
                  "`agent_payments_enabled: true` lets shoppers' AI agents pay with it. It is refused with 422 on a method whose " \
                  '`agent_payments_supported` is false, and while any of its `agent_payment_requirements` is `unmet`.'
      admin_scope :write, :settings

      admin_sdk_example 'payment-methods/update'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true
      request_body_for

      response '200', 'payment method updated' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { { name: 'Cheque', storefront_visible: false, position: 2 } }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['name']).to eq('Cheque')
        end
      end

      response '422', 'agent payments not supported by the payment method' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { { agent_payments_enabled: true } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['error']['details']).to have_key('agent_payments_enabled')
        end
      end
    end
  end

  path '/api/v3/admin/payment_methods/{id}/test_agent_payment' do
    post 'Run a test payment for AI agents' do
      tags 'Payment Methods'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Checks that shoppers' AI agents can pay with this payment method. The provider issues a test
        credential, authorizes a small amount and cancels it, in its test mode only, so no money moves
        and no order is created. A failed payment answers 200 with the provider's error message. A
        payment method whose provider cannot run one, or one that is not in its provider's test mode,
        answers 422 with `agent_payment_test_unsupported`.
      DESC
      admin_scope :write, :settings

      admin_sdk_example 'payment-methods/test-agent-payment'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true

      let(:'x-spree-api-key') { secret_api_key.plaintext_token }
      let(:id) { payment_method.prefixed_id }

      response '200', 'test payment run' do
        schema '$ref' => '#/components/schemas/AgentPaymentTestResult'

        before do
          allow_any_instance_of(Spree::PaymentMethod::Check).to receive(:test_agent_payment).
            and_return(Spree::AgentPayments::TestPayment.new(status: 'succeeded'))
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['succeeded']).to be(true)
        end
      end

      response '422', 'test payment not supported' do
        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['error']['code']).to eq('agent_payment_test_unsupported')
        end
      end
    end
  end

  path '/api/v3/admin/payment_methods/{payment_method_id}/rules' do
    let(:payment_method_id) { payment_method.prefixed_id }
    let(:'x-spree-api-key') { secret_api_key.plaintext_token }

    get 'List payment method rules' do
      tags 'Payment Methods'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Returns the conditions a payment method must meet to be offered at storefront checkout, ' \
                  'such as a channel, a market or an order total range. Every rule must pass; ' \
                  'a method with no rules is offered everywhere. Payments taken in the dashboard ignore rules.'
      admin_scope :read, :settings

      admin_sdk_example 'payment-methods/rules-list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :payment_method_id, in: :path, type: :string, required: true
      filter_parameters_for

      response '200', 'rules found' do
        let!(:rule) { Spree::PaymentMethodRules::CompanyRule.create!(payment_method: payment_method) }

        schema SwaggerSchemaHelpers.paginated('PaymentMethodRule')

        run_test! do |response|
          expect(JSON.parse(response.body)['data'].pluck('id')).to include(rule.prefixed_id)
        end
      end
    end

    post 'Create a payment method rule' do
      tags 'Payment Methods'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Adds a condition to a payment method. `type` is a rule kind from the
        payment method rule types endpoint, and `preferences` takes the values
        its schema declares. Each kind can appear once per method. To run two
        accounts of one provider, give each payment method a `market_rule`
        with its own markets.
      DESC
      admin_scope :write, :settings

      admin_sdk_example 'payment-methods/rules-create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :payment_method_id, in: :path, type: :string, required: true
      request_body_for

      response '201', 'rule created' do
        let(:body) { { type: 'order_total_rule', preferences: { min_totals: { USD: '5000.00' } } } }

        schema '$ref' => '#/components/schemas/PaymentMethodRule'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['type']).to eq('order_total_rule')
        end
      end

      response '422', 'unknown rule type' do
        let(:body) { { type: 'not_a_rule' } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/admin/payment_methods/{payment_method_id}/rules/{id}' do
    let(:payment_method_id) { payment_method.prefixed_id }
    let(:'x-spree-api-key') { secret_api_key.plaintext_token }
    let(:rule) { Spree::PaymentMethodRules::CompanyRule.create!(payment_method: payment_method) }
    let(:id) { rule.prefixed_id }

    patch 'Update a payment method rule' do
      tags 'Payment Methods'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description "Changes a rule's settings. Its `type` is fixed once created. To stop applying a rule, delete it."
      admin_scope :write, :settings

      admin_sdk_example 'payment-methods/rules-update'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :payment_method_id, in: :path, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true
      request_body_for

      response '200', 'rule updated' do
        let(:body) { { preferences: { company_orders_only: false } } }

        schema '$ref' => '#/components/schemas/PaymentMethodRule'

        run_test! do |response|
          expect(JSON.parse(response.body).dig('preferences', 'company_orders_only')).to be(false)
        end
      end
    end

    delete 'Delete a payment method rule' do
      tags 'Payment Methods'
      security [api_key: [], bearer_auth: []]
      description 'Removes a condition from a payment method.'
      admin_scope :write, :settings

      admin_sdk_example 'payment-methods/rules-delete'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :payment_method_id, in: :path, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true

      response '204', 'rule deleted' do
        run_test!
      end
    end
  end

  path '/api/v3/admin/payment_method_rules/types' do
    get 'List available payment method rule types' do
      tags 'Payment Methods'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Enumerates the registered payment method rule kinds with their names, descriptions and preference schemas, ' \
                  'for building an "Add condition" picker. Extensions can register their own rule kinds, ' \
                  'which appear here too.'
      admin_scope :read, :settings

      admin_sdk_example 'payment-methods/rule-types'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true

      response '200', 'types found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        schema SwaggerSchemaHelpers.list(SwaggerSchemaHelpers.ref('ResourceTypeDefinition'))

        run_test! do |response|
          data = JSON.parse(response.body)['data']
          expect(data.pluck('type')).to include('channel_rule', 'market_rule', 'order_total_rule')
          expect(data.first).to include('label', 'description', 'schema')
        end
      end
    end
  end
end
