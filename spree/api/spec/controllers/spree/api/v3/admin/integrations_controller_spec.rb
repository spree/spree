require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::IntegrationsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  before { request.headers.merge!(headers) }

  # A representative carrier integration: one secret, one plain preference,
  # connection check controlled per example.
  let(:integration_class) do
    Class.new(Spree::Integration) do
      preference :api_key, :password
      preference :account_number, :string

      def self.name = 'TestIntegrations::Carrier'
      def self.integration_group = 'shipping'
      def self.connection_preferences = %i[api_key]

      def can_connect?
        preferred_api_key == 'valid-key' || begin
          self.connection_error_message = 'invalid api key'
          false
        end
      end
    end
  end

  before do
    stub_const('TestIntegrations::Carrier', integration_class)
    Spree.integrations << 'TestIntegrations::Carrier'
  end

  after { Spree.integrations.delete('TestIntegrations::Carrier') }

  describe 'GET #types' do
    it 'lists registered types with their configuration schema' do
      get :types, as: :json

      expect(response).to have_http_status(:ok)
      entry = json_response['data'].find { |row| row['type'] == 'carrier' }
      expect(entry['name']).to eq('Carrier')
      expect(entry['group']).to eq('shipping')
      expect(entry['schema']['properties'].keys).to match_array(%w[api_key account_number])
    end

    describe 'gallery metadata' do
      it 'serves the class description and no logo or setup guide by default' do
        allow(TestIntegrations::Carrier).to receive(:description).and_return('Ships things')

        get :types, as: :json

        entry = json_response['data'].find { |row| row['type'] == 'carrier' }
        expect(entry['description']).to eq('Ships things')
        expect(entry['logo_url']).to be_nil
        expect(entry['docs_url']).to be_nil
      end

      it 'serves the declared logo and setup guide urls untouched' do
        allow(TestIntegrations::Carrier).to receive_messages(
          logo_url: 'https://cdn.example.com/logo.svg',
          docs_url: 'https://docs.example.com/carrier'
        )

        get :types, as: :json

        entry = json_response['data'].find { |row| row['type'] == 'carrier' }
        expect(entry['logo_url']).to eq('https://cdn.example.com/logo.svg')
        expect(entry['docs_url']).to eq('https://docs.example.com/carrier')
      end
    end
  end

  describe 'call log counts' do
    let(:logging_class) do
      Class.new(Spree::Integration) do
        def self.name = 'TestIntegrations::TaxService'
        def self.call_log? = true
      end
    end

    before do
      stub_const('TestIntegrations::TaxService', logging_class)
      Spree.integrations << 'TestIntegrations::TaxService'
    end

    after { Spree.integrations.delete('TestIntegrations::TaxService') }

    it 'counts the calls and the failed calls of an integration that keeps a call log' do
      integration = TestIntegrations::TaxService.create!(store: store)
      Spree::IntegrationLog.create!(operation: 'create_transaction', integration: integration, status: 201)
      Spree::IntegrationLog.create!(operation: 'create_transaction', integration: integration, status: 400)
      Spree::IntegrationLog.create!(
        operation: 'create_transaction',
        integration: integration,
        status: nil,
        error: 'Faraday::TimeoutError'
      )

      get :show, params: { id: integration.prefixed_id }, as: :json

      expect(json_response).to include('call_log_count' => 3, 'failed_call_log_count' => 2)
    end

    it 'leaves the counts out of a list, which would count each record' do
      Spree::IntegrationLog.create!(
        operation: 'create_transaction',
        integration: TestIntegrations::TaxService.create!(store: store),
        status: 200
      )

      get :index, as: :json

      expect(json_response['data'].pluck('type')).to include('tax_service')
      expect(json_response['data']).to all(satisfy { |row| !row.key?('call_log_count') && !row.key?('failed_call_log_count') })
    end

    it_behaves_like 'a list without N+1 queries' do
      subject { get :index, as: :json }

      let(:second_logging_class) do
        Class.new(Spree::Integration) do
          def self.name = 'TestIntegrations::Erp'
          def self.call_log? = true
        end
      end

      before do
        stub_const('TestIntegrations::Erp', second_logging_class)
        Spree.integrations << 'TestIntegrations::Erp'
        [TestIntegrations::TaxService, TestIntegrations::Erp].each do |klass|
          Spree::IntegrationLog.create!(operation: 'create_transaction', integration: klass.create!(store: store), status: 200)
        end
      end

      after { Spree.integrations.delete('TestIntegrations::Erp') }
    end

    it 'answers null for an integration whose type keeps none' do
      integration = TestIntegrations::Carrier.create!(store: store)

      get :show, params: { id: integration.prefixed_id }, as: :json

      expect(json_response).to include('call_log_count' => nil, 'failed_call_log_count' => nil)
    end
  end

  describe 'POST #create' do
    it 'creates from the wire shorthand with typed preferences' do
      post :create, params: { type: 'carrier', preferences: { api_key: 'valid-key', account_number: '123' } }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['type']).to eq('carrier')
      expect(json_response['preferences']['account_number']).to eq('123')
      # Secrets never leave the server in plaintext.
      expect(json_response['preferences']['api_key']).to start_with('••••')

      integration = store.integrations.last
      expect(integration.preferred_api_key).to eq('valid-key')
      expect(integration.active).to be false
    end

    it 'rejects unregistered types' do
      post :create, params: { type: 'nonexistent', preferences: {} }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('unknown_integration_type')
    end

    it 'blocks activation when the connection fails' do
      post :create, params: { type: 'carrier', active: true, preferences: { api_key: 'wrong' } }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['details']['base']).to include(
        hash_including('message' => 'invalid api key')
      )
      expect(json_response['error']['message']).to eq('invalid api key')
    end
  end

  describe 'PATCH #update' do
    let!(:integration) { TestIntegrations::Carrier.create!(store: store, preferences: { api_key: 'valid-key' }) }

    it 'keeps the stored secret when the masked value round-trips' do
      patch :update, params: { id: integration.prefixed_id, preferences: { api_key: '••••-key', account_number: '55' } }, as: :json

      expect(response).to have_http_status(:ok)
      expect(integration.reload.preferred_api_key).to eq('valid-key')
      expect(integration.preferred_account_number).to eq('55')
    end

    it 'activates when the connection succeeds' do
      patch :update, params: { id: integration.prefixed_id, active: true }, as: :json

      expect(response).to have_http_status(:ok)
      expect(integration.reload.active).to be true
    end

    context 'when the integration is active' do
      before { integration.update!(active: true) }

      it 'refuses a changed key that fails the connection check and keeps the stored one' do
        patch :update, params: { id: integration.prefixed_id, active: true, preferences: { api_key: 'wrong' } }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['message']).to eq('invalid api key')
        integration.reload
        expect(integration.preferred_api_key).to eq('valid-key')
        expect(integration.active).to be true
      end

      it 'makes no check when the masked key round-trips with another change' do
        expect_any_instance_of(TestIntegrations::Carrier).not_to receive(:can_connect?)

        patch :update, params: { id: integration.prefixed_id, active: true, preferences: { api_key: '••••-key', account_number: '55' } }, as: :json

        expect(response).to have_http_status(:ok)
        expect(integration.reload.preferred_account_number).to eq('55')
      end
    end

    it 'returns 404 for another store integration' do
      other = TestIntegrations::Carrier.create!(store: spree_stores(:other), preferences: { api_key: 'valid-key' })

      patch :update, params: { id: other.prefixed_id, active: true }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'POST #test' do
    it 'reports a live connection check without persisting anything' do
      integration = TestIntegrations::Carrier.create!(store: store, preferences: { api_key: 'wrong' })

      post :test, params: { id: integration.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['connected']).to be false
      expect(json_response['error_message']).to eq('invalid api key')
    end
  end

  describe 'DELETE #destroy' do
    it 'disconnects the integration' do
      integration = TestIntegrations::Carrier.create!(store: store)

      delete :destroy, params: { id: integration.prefixed_id }, as: :json

      expect(response).to have_http_status(:no_content)
      expect(store.integrations.count).to eq(0)
    end
  end
end
