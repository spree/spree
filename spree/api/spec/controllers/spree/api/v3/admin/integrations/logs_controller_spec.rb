require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Integrations::LogsController, type: :controller do
  render_views

  include_context 'API v3 Admin'

  let(:integration_class) do
    Class.new(Spree::Integration) do
      def self.name = 'TestIntegrations::Logged'
      def self.call_log? = true
    end
  end
  let(:integration) { TestIntegrations::Logged.create!(store: store) }
  let(:log) do
    Spree::IntegrationLog.create!(integration: integration, operation: 'quote', status: 200, duration_ms: 12,
                                  request: { 'lines' => 1 }, response: { 'tax' => 1 })
  end

  before do
    stub_const('TestIntegrations::Logged', integration_class)
    Spree.integrations << 'TestIntegrations::Logged'
    log
    request.headers['Authorization'] = "Bearer #{jwt_token}"
  end

  after { Spree.integrations.delete('TestIntegrations::Logged') }

  def staffer_with(*permissions)
    Spree.admin_user_class.create!(email: 'staffer@example.com', password: 'secret123').tap do |user|
      Spree::RoleUser.create!(
        user: user,
        role: Spree::Role.create!(name: "role-#{permissions.join}", permissions: permissions, resource: store)
      )
    end
  end

  def jwt_for(user)
    Spree::Api::V3::TestingSupport.generate_jwt(user, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_ADMIN)
  end

  context 'as a staffer whose role grants read_integrations' do
    let(:jwt_token) { jwt_for(staffer_with('read_integrations')) }

    it 'lists the calls' do
      get :index, params: { integration_id: integration.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['data'].pluck('id')).to eq([log.prefixed_id])
    end

    it_behaves_like 'a list without N+1 queries' do
      subject { get :index, params: { integration_id: integration.prefixed_id }, as: :json }

      before { Spree::IntegrationLog.create!(integration: integration, operation: 'ping', status: 200, duration_ms: 5) }
    end

    # The bodies carry what the service was sent, such as an order's addresses.
    it 'opens a call without its bodies' do
      get :show, params: { integration_id: integration.prefixed_id, id: log.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body).to include('id' => log.prefixed_id, 'status' => 200)
      expect(body).not_to include('request', 'response')
    end
  end

  context 'as a staffer whose role also grants the permission the bodies need' do
    let(:jwt_token) { jwt_for(staffer_with('read_integrations', 'read_orders')) }

    it 'opens a call with its bodies' do
      get :show, params: { integration_id: integration.prefixed_id, id: log.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include('request' => { 'lines' => 1 }, 'response' => { 'tax' => 1 })
    end
  end

  context 'when the integration names another permission for its bodies' do
    let(:jwt_token) { jwt_for(staffer_with('read_integrations', 'read_orders')) }

    before { integration_class.define_singleton_method(:call_log_body_permission) { 'read_customers' } }

    it 'shows them only to a holder of that one' do
      get :show, params: { integration_id: integration.prefixed_id, id: log.prefixed_id }, as: :json

      expect(response.parsed_body).not_to include('request')
    end
  end

  context 'as a staffer whose role lacks it' do
    let(:jwt_token) { jwt_for(staffer_with('read_orders')) }

    # The integration itself is out of reach, so its calls are not found.
    it 'cannot open a call' do
      get :show, params: { integration_id: integration.prefixed_id, id: log.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end
end
