require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::WebhookEndpointsController, type: :controller do
  render_views

  include_context 'API v3 Admin authenticated'

  before { request.headers.merge!(headers) }

  let!(:endpoint) do
    Spree::WebhookEndpoint.create!(
      store: store, name: 'Test endpoint', url: 'https://example.com/webhooks/test',
      subscriptions: %w[order.created order.completed product.created]
    )
  end

  describe 'GET #index' do
    subject { get :index, as: :json }

    it 'returns the store webhook endpoints' do
      subject
      expect(response).to have_http_status(:ok)
      expect(json_response['data'].map { |e| e['id'] }).to include(endpoint.prefixed_id)
    end

    it 'never exposes the secret_key on list responses' do
      subject
      list_entry = json_response['data'].find { |e| e['id'] == endpoint.prefixed_id }
      expect(list_entry['secret_key']).to be_nil
    end
  end

  describe 'GET #show' do
    subject { get :show, params: { id: endpoint.prefixed_id }, as: :json }

    it 'returns the endpoint with subscriptions' do
      subject
      expect(response).to have_http_status(:ok)
      expect(json_response['name']).to eq('Test endpoint')
      expect(json_response['subscriptions']).to eq(%w[order.created order.completed product.created])
    end

    context 'with a mix of successful and failed deliveries' do
      before do
        Spree::WebhookDelivery.create!(
          event_name: 'order.created',
          payload: { event: 'order.created', data: { id: 1 } },
          response_code: 200,
          execution_time: 150,
          success: true,
          delivered_at: Time.current,
          webhook_endpoint: endpoint
        )
        Spree::WebhookDelivery.create!(
          event_name: 'order.created',
          payload: { event: 'order.created', data: { id: 1 } },
          response_code: 200,
          execution_time: 150,
          success: true,
          delivered_at: Time.current,
          webhook_endpoint: endpoint
        )
        Spree::WebhookDelivery.create!(
          event_name: 'order.created',
          payload: { event: 'order.created', data: { id: 1 } },
          response_code: 500,
          execution_time: 200,
          success: false,
          delivered_at: Time.current,
          webhook_endpoint: endpoint
        )
      end

      it 'returns the lifetime delivery counters used by the health summary' do
        subject
        expect(json_response['total_delivery_count']).to eq(3)
        expect(json_response['successful_delivery_count']).to eq(2)
        expect(json_response['failed_delivery_count']).to eq(1)
      end
    end
  end

  describe 'POST #create' do
    subject { post :create, params: params, as: :json }

    let(:params) do
      {
        name: 'Order webhooks',
        url: 'https://example.com/hook',
        active: true,
        subscriptions: %w[order.created order.completed]
      }
    end

    it 'creates the endpoint and returns the plaintext secret_key exactly once' do
      expect { subject }.to change(Spree::WebhookEndpoint, :count).by(1)
      expect(response).to have_http_status(:created)
      created = Spree::WebhookEndpoint.last
      expect(json_response['id']).to eq(created.prefixed_id)
      expect(json_response['secret_key']).to be_present
      expect(json_response['secret_key']).to eq(created.secret_key)
    end

    # A password reset token is as good as the customer's account, so the
    # webhooks permission alone cannot route one to an endpoint.
    context 'subscribing to customer password resets' do
      let(:params) { { url: 'https://example.com/hook', subscriptions: %w[customer.password_reset_requested] } }

      context 'with only the webhooks permission' do
        let(:caller_key) do
          Spree::ApiKey.create!(
            name: 'API key 1',
            server_side: false,
            key_type: 'secret',
            store: store,
            scopes: %w[write_webhooks]
          )
        end
        let(:headers) { { 'x-spree-api-key' => caller_key.plaintext_token } }

        it 'is forbidden' do
          expect { subject }.not_to change(Spree::WebhookEndpoint, :count)
          expect(response).to have_http_status(:forbidden)
        end

        context 'when the event name is padded with whitespace the model strips' do
          let(:params) { { url: 'https://example.com/hook', subscriptions: [' customer.password_reset_requested '] } }

          it 'is forbidden' do
            expect { subject }.not_to change(Spree::WebhookEndpoint, :count)
            expect(response).to have_http_status(:forbidden)
          end
        end
      end

      context 'with permission to manage customers' do
        let(:caller_key) do
          Spree::ApiKey.create!(
            name: 'API key 2',
            server_side: false,
            key_type: 'secret',
            store: store,
            scopes: %w[write_webhooks write_customers]
          )
        end
        let(:headers) { { 'x-spree-api-key' => caller_key.plaintext_token } }

        it 'creates the endpoint' do
          expect { subject }.to change(Spree::WebhookEndpoint, :count).by(1)
        end
      end
    end

    # Every event carries the full record it is about, so the webhooks
    # permission alone cannot route orders or customers to a URL.
    context 'with only the webhooks permission' do
      let(:caller_key) do
        Spree::ApiKey.create!(
          name: 'API key 3',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: %w[write_webhooks]
        )
      end
      let(:headers) { { 'x-spree-api-key' => caller_key.plaintext_token } }

      %w[* order.*].each do |subscription|
        context "subscribing to #{subscription}" do
          let(:params) { { url: 'https://example.com/hook', subscriptions: [subscription] } }

          it 'is forbidden and names the missing permissions' do
            expect { subject }.not_to change(Spree::WebhookEndpoint, :count)
            expect(response).to have_http_status(:forbidden)
            expect(json_response['error']['details']['required_permissions']).to include('read_orders')
          end
        end
      end

      context 'with no subscriptions, which means every event' do
        let(:params) { { url: 'https://example.com/hook' } }

        it 'is forbidden' do
          expect { subject }.not_to change(Spree::WebhookEndpoint, :count)
          expect(response).to have_http_status(:forbidden)
        end
      end
    end

    context 'with the webhooks and orders permissions' do
      let(:caller_key) do
        Spree::ApiKey.create!(
          name: 'API key 4',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: %w[write_webhooks read_orders]
        )
      end
      let(:headers) { { 'x-spree-api-key' => caller_key.plaintext_token } }
      let(:params) { { url: 'https://example.com/hook', subscriptions: %w[order.* cart.updated] } }

      it 'creates an endpoint for order events' do
        expect { subject }.to change(Spree::WebhookEndpoint, :count).by(1)
      end

      context 'subscribing to every event' do
        let(:params) { { url: 'https://example.com/hook', subscriptions: %w[*] } }

        it 'is forbidden' do
          expect { subject }.not_to change(Spree::WebhookEndpoint, :count)
          expect(response).to have_http_status(:forbidden)
          expect(json_response['error']['details']['required_permissions']).to include('read_customers')
          expect(json_response['error']['details']['required_permissions']).not_to include('read_orders')
        end
      end
    end

    context 'as a staff member whose role cannot read orders' do
      let(:admin_user) do
        Spree.admin_user_class.create!(email: 'staffer@example.com', password: 'secret123').tap do |user|
          Spree::RoleUser.create!(
            user: user,
            role: Spree::Role.create!(name: 'Integrations', resource: store, permissions: %w[write_webhooks])
          )
        end
      end
      let(:params) { { url: 'https://example.com/hook', subscriptions: %w[order.placed] } }

      it 'is forbidden' do
        expect { subject }.not_to change(Spree::WebhookEndpoint, :count)
        expect(response).to have_http_status(:forbidden)
      end
    end

    context 'when the url is invalid' do
      let(:params) { { url: 'not-a-url', subscriptions: [] } }

      it 'returns a validation error' do
        subject
        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('validation_error')
      end
    end

    context 'when a subscription is not an event name or pattern' do
      let(:params) { { url: 'https://example.com/hook', subscriptions: ['order.(placed|canceled)'] } }

      it 'returns a validation error on subscriptions' do
        subject
        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['details']).to have_key('subscriptions')
      end
    end
  end

  describe 'PATCH #update' do
    subject { patch :update, params: { id: endpoint.prefixed_id, **params }, as: :json }

    let(:params) { { name: 'Renamed', active: false } }

    it 'updates editable attributes' do
      subject
      expect(response).to have_http_status(:ok)
      endpoint.reload
      expect(endpoint.name).to eq('Renamed')
      expect(endpoint.active).to eq(false)
    end

    it 'does not return the secret_key on subsequent reads' do
      subject
      expect(json_response['secret_key']).to be_nil
    end

    context 'on an endpoint that receives customer password resets' do
      let(:caller_key) do
        Spree::ApiKey.create!(
          name: 'API key 5',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: %w[write_webhooks]
        )
      end
      let(:headers) { { 'x-spree-api-key' => caller_key.plaintext_token } }

      before { endpoint.update!(subscriptions: %w[customer.password_reset_requested]) }

      it 'refuses to repoint it with only the webhooks permission' do
        patch :update, params: { id: endpoint.prefixed_id, url: 'https://attacker.example/hook' }, as: :json

        expect(response).to have_http_status(:forbidden)
        expect(endpoint.reload.url).not_to eq('https://attacker.example/hook')
      end

      it 'still allows renaming it' do
        patch :update, params: { id: endpoint.prefixed_id, name: 'Renamed' }, as: :json

        expect(response).to have_http_status(:ok)
      end
    end

    context 'on an order endpoint, with only the webhooks permission' do
      let(:caller_key) do
        Spree::ApiKey.create!(
          name: 'API key 6',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: %w[write_webhooks]
        )
      end
      let(:headers) { { 'x-spree-api-key' => caller_key.plaintext_token } }

      it 'refuses to repoint it' do
        patch :update, params: { id: endpoint.prefixed_id, url: 'https://attacker.example/hook' }, as: :json

        expect(response).to have_http_status(:forbidden)
        expect(endpoint.reload.url).not_to eq('https://attacker.example/hook')
      end

      it 'refuses to widen it to every event' do
        patch :update, params: { id: endpoint.prefixed_id, subscriptions: %w[*] }, as: :json

        expect(response).to have_http_status(:forbidden)
        expect(endpoint.reload.subscriptions).not_to include('*')
      end

      it 'still allows pausing it' do
        patch :update, params: { id: endpoint.prefixed_id, active: false }, as: :json

        expect(response).to have_http_status(:ok)
      end
    end

    # A delivery goes to the URL the endpoint has when it runs, so a new URL
    # also receives what is still queued, whatever the new subscriptions say.
    context 'with a password reset still queued for the endpoint' do
      let(:caller_key) do
        Spree::ApiKey.create!(
          name: 'API key 7',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: %w[write_webhooks]
        )
      end
      let(:headers) { { 'x-spree-api-key' => caller_key.plaintext_token } }

      before do
        Spree::WebhookDelivery.create!(
          payload: { event: 'order.created', data: { id: 1 } },
          webhook_endpoint: endpoint,
          event_name: 'customer.password_reset_requested'
        )
      end

      it 'refuses to repoint it, even with harmless subscriptions' do
        patch :update, params: { id: endpoint.prefixed_id, url: 'https://attacker.example/hook', subscriptions: %w[webhook.test] },
                       as: :json

        expect(response).to have_http_status(:forbidden)
        expect(json_response['error']['details']['required_permissions']).to include('write_customers')
        expect(endpoint.reload.url).not_to eq('https://attacker.example/hook')
      end
    end

    # A failed delivery is retried with its secrets to the endpoint's URL.
    context 'with a failed password reset delivery still being retried' do
      let(:caller_key) do
        Spree::ApiKey.create!(
          name: 'API key 8',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: %w[write_webhooks]
        )
      end
      let(:headers) { { 'x-spree-api-key' => caller_key.plaintext_token } }

      before do
        Spree::WebhookDelivery.create!(
          payload: { event: 'order.created', data: { id: 1 } },
          response_code: 500,
          execution_time: 200,
          success: false,
          delivered_at: Time.current,
          webhook_endpoint: endpoint,
          event_name: 'customer.password_reset_requested'
        )
      end

      it 'refuses to repoint it' do
        patch :update, params: { id: endpoint.prefixed_id, url: 'https://attacker.example/hook', subscriptions: %w[webhook.test] },
                       as: :json

        expect(response).to have_http_status(:forbidden)
        expect(endpoint.reload.url).not_to eq('https://attacker.example/hook')
      end
    end

    context 'when another request changes the subscriptions before the URL change is checked' do
      let(:caller_key) do
        Spree::ApiKey.create!(
          name: 'API key 9',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: %w[write_webhooks read_orders]
        )
      end
      let(:headers) { { 'x-spree-api-key' => caller_key.plaintext_token } }

      before do
        endpoint.update!(subscriptions: %w[order.*])
        allow_any_instance_of(Spree::WebhookEndpoint).to receive(:lock!).and_wrap_original do |original, *args|
          Spree::WebhookEndpoint.where(id: endpoint.id).update_all(subscriptions: %w[customer.*])
          original.call(*args)
        end
      end

      it 'checks the URL change against the subscriptions saved meanwhile' do
        patch :update, params: { id: endpoint.prefixed_id, url: 'https://attacker.example/hook' }, as: :json

        expect(response).to have_http_status(:forbidden)
        expect(endpoint.reload.url).not_to eq('https://attacker.example/hook')
      end
    end

    context 'subscribing to customer password resets with a whitespace-padded name' do
      let(:caller_key) do
        Spree::ApiKey.create!(
          name: 'API key 10',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: %w[write_webhooks]
        )
      end
      let(:headers) { { 'x-spree-api-key' => caller_key.plaintext_token } }

      it 'is forbidden with only the webhooks permission' do
        patch :update, params: { id: endpoint.prefixed_id, subscriptions: [' customer.password_reset_requested '] }, as: :json

        expect(response).to have_http_status(:forbidden)
        expect(endpoint.reload.subscriptions).not_to include('customer.password_reset_requested')
      end
    end
  end

  describe 'DELETE #destroy' do
    subject { delete :destroy, params: { id: endpoint.prefixed_id }, as: :json }

    it 'soft-deletes the endpoint' do
      subject
      expect(response).to have_http_status(:no_content)
      expect(endpoint.reload.deleted_at).to be_present
    end
  end

  describe 'PATCH #disable / #enable' do
    it 'flips the endpoint inactive and back' do
      patch :disable, params: { id: endpoint.prefixed_id }, as: :json
      expect(response).to have_http_status(:ok)
      expect(endpoint.reload.active).to eq(false)
      expect(endpoint.disabled_at).to be_present

      patch :enable, params: { id: endpoint.prefixed_id }, as: :json
      expect(response).to have_http_status(:ok)
      expect(endpoint.reload.active).to eq(true)
      expect(endpoint.disabled_at).to be_nil
    end
  end

  describe 'POST #send_test' do
    subject { post :send_test, params: { id: endpoint.prefixed_id }, as: :json }

    it 'creates a webhook.test delivery and returns it' do
      expect { subject }.to change { endpoint.webhook_deliveries.count }.by(1)
      expect(response).to have_http_status(:created)
      expect(json_response['event_name']).to eq('webhook.test')
    end
  end
end
