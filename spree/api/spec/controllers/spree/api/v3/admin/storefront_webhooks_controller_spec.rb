require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::StorefrontWebhooksController, type: :controller do
  render_views

  include_context 'API v3 Admin authenticated'

  let(:webhook_url) { 'https://shop.example.com/api/webhooks/spree' }

  before do
    request.headers.merge!(headers)
    allow(Resolv).to receive(:getaddresses).and_return(['93.184.216.34'])
    store.update!(preferred_storefront_url: 'https://shop.example.com')
  end

  describe 'GET #show' do
    it 'reports a storefront with no endpoint' do
      get :show, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).to include(
        'url' => webhook_url,
        'status' => 'not_connected',
        'subscriptions' => Spree::StorefrontWebhook::SUBSCRIPTIONS,
        'endpoint' => nil
      )
    end

    it 'returns the connected endpoint without its secret' do
      endpoint = create(:webhook_endpoint, store: store, url: webhook_url)

      get :show, as: :json

      expect(json_response['status']).to eq('connected')
      expect(json_response['endpoint']).to include('id' => endpoint.prefixed_id, 'secret_key' => nil)
    end
  end

  describe 'POST #create' do
    subject { post :create, as: :json }

    it 'creates the endpoint and returns its secret once' do
      expect { subject }.to change(store.webhook_endpoints, :count).by(1)

      expect(response).to have_http_status(:created)
      endpoint = store.webhook_endpoints.find_by!(url: webhook_url)
      expect(json_response['status']).to eq('connected')
      expect(json_response['endpoint']).to include('id' => endpoint.prefixed_id, 'secret_key' => endpoint.secret_key)
    end

    it 'replaces an endpoint at an old storefront URL' do
      outdated = create(:webhook_endpoint, store: store, name: 'Storefront', url: 'https://old.example.com/api/webhooks/spree')

      subject

      expect(response).to have_http_status(:created)
      expect(outdated.reload).to be_deleted
    end

    it 'refuses when already connected' do
      create(:webhook_endpoint, store: store, url: webhook_url)

      expect { subject }.not_to change(Spree::WebhookEndpoint, :count)
      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['message']).to eq('The storefront webhook is already connected')
    end

    it 'refuses without a storefront URL' do
      store.update!(preferred_storefront_url: nil)

      expect { subject }.not_to change(Spree::WebhookEndpoint, :count)
      expect(response).to have_http_status(:unprocessable_content)
    end

    # Every event carries the full record it is about, so the webhooks
    # permission alone cannot route products to a URL.
    context 'with only the webhooks permission' do
      let(:caller_key) { create(:api_key, :secret, store: store, scopes: %w[write_webhooks]) }
      let(:headers) { { 'x-spree-api-key' => caller_key.plaintext_token } }

      it 'is forbidden and names the missing permissions' do
        expect { subject }.not_to change(Spree::WebhookEndpoint, :count)
        expect(response).to have_http_status(:forbidden)
        expect(json_response['error']['details']['required_permissions']).to contain_exactly('read_products', 'read_collections', 'read_settings')
      end
    end
  end

  describe 'PATCH #update' do
    subject { patch :update, as: :json }

    it 'points the outdated endpoint at the storefront URL and keeps its secret' do
      outdated = create(:webhook_endpoint, store: store, name: 'Storefront', url: 'https://old.example.com/api/webhooks/spree')

      subject

      expect(response).to have_http_status(:ok)
      expect(json_response['status']).to eq('connected')
      expect(json_response['endpoint']).to include('id' => outdated.prefixed_id, 'secret_key' => nil)
      expect(outdated.reload.url).to eq(webhook_url)
    end

    it 'subscribes the endpoint at the storefront URL to the events it misses' do
      endpoint = create(:webhook_endpoint, store: store, url: webhook_url, subscriptions: ['order.placed'])

      subject

      expect(response).to have_http_status(:ok)
      expect(json_response['status']).to eq('connected')
      expect(endpoint.reload.subscriptions).to include('order.placed', 'product.updated')
    end

    it 'refuses when there is nothing to update' do
      subject

      expect(response).to have_http_status(:unprocessable_content)
    end
  end
end
