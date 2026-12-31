# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Admin Storefront API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  include_context 'API v3 Admin'

  use_record_fixtures :catalog

  let(:store) { spree_stores(:other) }
  let(:Authorization) { '' }
  let(:'x-spree-api-key') { secret_api_key.plaintext_token }
  let(:storefront) { Spree::Api::Storefront.new(store) }

  before do
    store.update!(preferred_storefront_url: 'https://shop.example.com')
    allow_any_instance_of(Spree::WebhookDelivery).to receive(:queue_for_delivery!)
  end

  def json
    JSON.parse(response.body)
  end

  def scoped_key(*scopes)
    create_api_key(name: "Key with #{scopes.size} scopes", store: store, scopes: scopes).plaintext_token
  end

  path '/api/v3/admin/storefront' do
    get 'Get the storefront' do
      tags 'Settings'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        The address customers shop at, whether storefront sync works, and the settings the storefront
        follows: who can browse, how checkout behaves and what an address asks for. Storefront sync clears the
        storefront's cache whenever the catalog or the store's details change, so shoppers see
        changes right away. `status` is one of:

        - `not_connected`: the store has no storefront URL.
        - `sync_off`, `needs_update`, `sync_paused`: the storefront is not sent every change. Update
          the storefront with the same URL to turn sync on, bring it up to date or resume it.
        - `checking`: a test event was just sent. Read the status again in a few seconds.
        - `unknown`: the storefront has not answered yet. Check it.
        - `working`: the storefront clears its cache.
        - `key_missing`: the storefront has no key in `SPREE_WEBHOOK_SECRET`.
        - `key_mismatch`: the storefront has a different key.
        - `unsupported`: the storefront does not support sync. The Spree Next.js storefront does.
        - `unreachable`: the storefront did not answer, or answered with an error.

        For a key problem, the merchant gets a new key in the dashboard under Settings → Storefront &
        checkout, sets it as `SPREE_WEBHOOK_SECRET` in the storefront and redeploys it.
      DESC
      admin_scope :read, :settings
      agent_tool true

      admin_sdk_example 'storefront/get'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true

      response '200', 'the storefront' do
        schema '$ref' => '#/components/schemas/Storefront'

        run_test! do
          expect(json).to eq('storefront_url' => 'https://shop.example.com', 'status' => 'sync_off', 'checked_at' => nil,
                             'key_id' => nil,
                             'sync_error' => nil, 'secret_key' => nil,
                             'storefront_access' => 'public', 'guest_checkout' => true,
                             'company_registration' => false, 'auto_approve_companies' => false,
                             'require_customer_email_confirmation' => false, 'seller_pages' => false,
                             'always_include_confirm_step' => false, 'company_field_enabled' => false,
                             'address_requires_phone' => false)
        end
      end

      response '401', 'unauthorized' do
        let(:'x-spree-api-key') { 'invalid' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end

    patch 'Update the storefront' do
      tags 'Settings'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Saves the address customers shop at, allows it to call the Store API, and turns storefront
        sync on there with a test event. The storefront answers the test within seconds, so read the
        status afterwards.

        Settings such as `guest_checkout` can be sent with the URL or without it. Without it they are
        only saved, and sync stays as it is. Send an empty body to bring sync up to date or resume it
        at the saved URL.

        The first time, the answer carries `secret_key`, which the storefront needs as
        `SPREE_WEBHOOK_SECRET`. It is shown only once and never to an AI assistant: a merchant who
        connected the storefront through one gets a key in the dashboard under Settings → Storefront
        & checkout.

        An address the store does not allow yet takes a store admin, or a key with `write_all`.
        Turning sync on also takes `write_webhooks` and the read permission for everything the
        events carry. Without them the URL is still saved, and `sync_error` says what is missing.
      DESC
      admin_scope :write, :settings
      agent_tool true

      admin_sdk_example 'storefront/update'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      let(:body) { { storefront_url: 'new-shop.example.com/en' } }

      response '200', 'storefront updated' do
        schema '$ref' => '#/components/schemas/Storefront'

        run_test! do
          expect(json).to include('storefront_url' => 'https://new-shop.example.com', 'status' => 'checking', 'sync_error' => nil)
          expect(json['secret_key']).to eq(storefront.endpoint.secret_key)
          expect(store.reload.preferred_storefront_url).to eq('https://new-shop.example.com')
          expect(store.allowed_origins.pluck(:origin)).to include('https://new-shop.example.com')
        end
      end

      response '403', 'a new address without admin authority' do
        let(:'x-spree-api-key') { scoped_key('write_settings', 'write_webhooks') }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test! do
          expect(store.reload.preferred_storefront_url).to eq('https://shop.example.com')
          expect(store.allowed_origins.pluck(:origin)).not_to include('https://new-shop.example.com')
        end
      end

      response '422', 'not a web address' do
        let(:body) { { storefront_url: 'ftp://shop.example.com' } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/admin/storefront/check' do
    post 'Check storefront sync' do
      tags 'Settings'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Sends the storefront a test event. It answers within seconds, so read the status afterwards. ' \
                  'Also takes `write_webhooks`.'
      admin_scope :write, :settings

      admin_sdk_example 'storefront/check'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true

      response '200', 'test event sent' do
        before { storefront.turn_on_sync! }

        schema '$ref' => '#/components/schemas/Storefront'

        run_test! { expect(json).to include('status' => 'checking', 'secret_key' => nil) }
      end

      response '403', 'without the webhooks permission' do
        let(:'x-spree-api-key') { scoped_key('write_settings') }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end

      response '422', 'storefront sync is off' do
        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test! { expect(json.dig('error', 'code')).to eq('storefront_sync_off') }
      end
    end
  end

  path '/api/v3/admin/storefront/renew_key' do
    post 'Get a new storefront sync key' do
      tags 'Settings'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Replaces the key the storefront checks events with, for when it was lost before it was set.
        The current key stops working at once: set the new one as `SPREE_WEBHOOK_SECRET` in the
        storefront and redeploy it. Takes `write_webhooks` too, and the read permission for
        everything the events carry.
      DESC
      admin_scope :write, :settings
      agent_tool false, reason: 'The new key is a secret an assistant is never shown, so renewing it there would only stop sync.'

      admin_sdk_example 'storefront/renew-key'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      before { storefront.turn_on_sync! }

      let(:body) { { key_id: storefront.key_id } }

      response '200', 'key renewed' do
        let!(:old_key) { storefront.secret_key }

        schema '$ref' => '#/components/schemas/Storefront'

        run_test! do
          expect(json['secret_key']).to be_present
          expect(json['secret_key']).not_to eq(old_key)
          expect(json['key_id']).not_to eq(body[:key_id])
          expect(store.webhook_endpoints.sole.secret_key).to eq(json['secret_key'])
        end
      end

      response '403', 'a caller who cannot read what the events carry' do
        let(:'x-spree-api-key') { scoped_key('write_settings', 'write_webhooks') }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test! { expect(json.dig('error', 'details', 'required_permissions')).to include('read_products') }
      end

      response '422', 'the key has changed since' do
        let(:body) { { key_id: storefront.key_id }.tap { storefront.renew_key! } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test! do
          expect(json.dig('error', 'code')).to eq('storefront_key_changed')
          expect(store.webhook_endpoints.sole.secret_key).to eq(storefront.secret_key)
        end
      end
    end
  end

  describe 'updating the settings the storefront follows' do
    let(:settings) do
      { storefront_access: 'prices_hidden', guest_checkout: false, company_registration: true,
        auto_approve_companies: true, require_customer_email_confirmation: true, seller_pages: true,
        always_include_confirm_step: true, company_field_enabled: true, address_requires_phone: true }
    end

    def update_storefront(params, key = scoped_key('write_settings'))
      patch '/api/v3/admin/storefront', params: params, headers: { 'x-spree-api-key' => key }, as: :json
    end

    it 'saves them without a URL and leaves sync as it is' do
      store.update!(preferred_storefront_url: nil)

      update_storefront(settings)

      expect(response).to have_http_status(:ok)
      expect(json).to include(settings.stringify_keys).and include('status' => 'not_connected', 'sync_error' => nil)
      expect(store.reload.slice(*settings.keys)).to eq(settings.stringify_keys)
      expect(store.webhook_endpoints).to be_empty
    end

    it 'saves them together with a new URL' do
      update_storefront(settings.merge(storefront_url: 'https://new-shop.example.com'), secret_api_key.plaintext_token)

      expect(json).to include('storefront_url' => 'https://new-shop.example.com', 'status' => 'checking')
      expect(store.reload.slice(*settings.keys)).to eq(settings.stringify_keys)
    end

    it 'saves nothing when the URL or a setting is refused' do
      update_storefront(settings.merge(storefront_url: 'https://new-shop.example.com'))
      expect(response).to have_http_status(:forbidden)

      update_storefront({ storefront_url: 'https://new-shop.example.com', guest_checkout: false, storefront_access: 'nobody' },
                        secret_api_key.plaintext_token)
      expect(response).to have_http_status(:unprocessable_content)
      expect(json.dig('error', 'details')).to have_key('storefront_access')

      expect(store.reload.slice(:preferred_guest_checkout, :preferred_storefront_url).values).to eq([true, 'https://shop.example.com'])
      expect(store.allowed_origins.where(origin: 'https://new-shop.example.com')).to be_empty
    end
  end

  describe 'updating the storefront when sync cannot be turned on' do
    def update_storefront(key, url = 'https://shop.example.com')
      patch '/api/v3/admin/storefront', params: { storefront_url: url }, headers: { 'x-spree-api-key' => key }, as: :json
    end

    before { store.allowed_origins.create!(origin: 'https://shop.example.com') }

    it 'names the permission missing, for an address already allowed' do
      update_storefront(scoped_key('write_settings'))
      expect(response).to have_http_status(:ok)
      expect(json).to include('status' => 'sync_off', 'sync_error' => /write_webhooks/)

      update_storefront(scoped_key('write_settings', 'write_webhooks'))
      expect(json).to include('status' => 'sync_off', 'sync_error' => /read_products/)
      expect(store.webhook_endpoints).to be_empty
    end

    it 'saves an address that cannot receive webhooks' do
      update_storefront(secret_api_key.plaintext_token, 'http://127.0.0.1:3001')

      expect(json).to include('storefront_url' => 'http://127.0.0.1:3001', 'status' => 'sync_off', 'sync_error' => be_present)
    end

    it "keeps the saved endpoint's status when a move is refused" do
      storefront.turn_on_sync!
      storefront.endpoint.webhook_deliveries.create!(
        event_name: 'product.updated', payload: { event: 'product.updated' }, success: true, response_code: 200, delivered_at: Time.current
      )

      update_storefront(secret_api_key.plaintext_token, 'http://127.0.0.1:3001')

      expect(json).to include('status' => 'needs_update', 'sync_error' => be_present)
    end

    it 'resumes a paused endpoint only for a caller who can read what it receives' do
      storefront.turn_on_sync!
      storefront.endpoint.disable!(notify: false)

      update_storefront(scoped_key('write_settings', 'write_webhooks'))

      expect(json).to include('status' => 'sync_paused', 'sync_error' => /read_products/)
    end

    it 'resumes an endpoint in place whatever it was sent before' do
      storefront.turn_on_sync!
      storefront.endpoint.webhook_deliveries.create!(event_name: 'order.placed', payload: { event: 'order.placed' })
      storefront.endpoint.disable!(notify: false)
      reads = Spree::WebhookEndpoint.permissions_to_receive(storefront.endpoint.subscriptions)
      expect(reads).not_to include('read_orders')

      update_storefront(scoped_key('write_settings', 'write_webhooks', *reads))

      expect(json).to include('status' => 'checking', 'sync_error' => nil)
    end

    it 'keeps the key of an endpoint switched off before the renewal takes its turn' do
      storefront.turn_on_sync!
      endpoint = storefront.endpoint
      key = endpoint.secret_key
      allow_any_instance_of(Spree::WebhookEndpoint).to receive(:with_lock).and_wrap_original do |original, &block|
        Spree::WebhookEndpoint.find(endpoint.id).disable!(notify: false)
        original.call(&block)
      end

      post '/api/v3/admin/storefront/renew_key', headers: { 'x-spree-api-key' => secret_api_key.plaintext_token }

      expect(json.dig('error', 'code')).to eq('storefront_sync_off')
      expect(endpoint.reload.secret_key).to eq(key)
    end

    it 'resumes sync at the saved address, without authority over addresses' do
      store.allowed_origins.destroy_all
      storefront.turn_on_sync!
      storefront.endpoint.disable!(notify: false)
      reads = Spree::WebhookEndpoint.permissions_to_receive(storefront.endpoint.subscriptions)

      patch '/api/v3/admin/storefront', headers: { 'x-spree-api-key' => scoped_key('write_settings', 'write_webhooks', *reads) }, as: :json

      expect(json).to include('storefront_url' => 'https://shop.example.com', 'status' => 'checking', 'sync_error' => nil)
      expect(store.allowed_origins).to be_empty
    end

    it 'needs an address when none is saved' do
      store.update!(preferred_storefront_url: nil)

      patch '/api/v3/admin/storefront', headers: { 'x-spree-api-key' => secret_api_key.plaintext_token }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'leaves alone an endpoint the caller may not update' do
      storefront.turn_on_sync!
      endpoint = storefront.endpoint
      key = endpoint.secret_key
      allow_any_instance_of(Spree::ApiKeyAbility).to receive(:can?).and_wrap_original do |original, action, subject, *rest|
        subject.is_a?(Spree::WebhookEndpoint) ? false : original.call(action, subject, *rest)
      end

      headers = { 'x-spree-api-key' => secret_api_key.plaintext_token }
      %w[check renew_key].each do |action|
        post "/api/v3/admin/storefront/#{action}", headers: headers
        expect(response).to have_http_status(:forbidden)
      end
      update_storefront(secret_api_key.plaintext_token, 'https://moved.example.com')

      expect(json['sync_error']).to match(/write_webhooks/)
      expect(endpoint.reload.slice(:url, :secret_key).values).to eq(['https://shop.example.com/api/webhooks/spree', key])
      expect(endpoint.webhook_deliveries).to be_empty
    end
  end
end
