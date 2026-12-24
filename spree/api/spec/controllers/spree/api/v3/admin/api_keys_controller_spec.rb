require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::ApiKeysController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin'

  before { request.headers.merge!(headers) }

  describe 'server_side through an API key' do
    let(:caller_key) do
      Spree::ApiKey.create!(
        name: 'API key 1',
        server_side: false,
        key_type: 'secret',
        store: store,
        scopes: ['write_api_keys']
      )
    end
    let(:headers) { { 'x-spree-api-key' => caller_key.plaintext_token } }

    it 'refuses to create a server-side key' do
      expect {
        post :create, params: { name: 'Storefront', key_type: 'publishable', server_side: true }, as: :json
      }.not_to change(Spree::ApiKey, :count)

      expect(response).to have_http_status(:forbidden)
      expect(json_response['error']['code']).to eq('access_denied')
    end

    it 'creates a publishable key that is not server-side' do
      post :create, params: { name: 'Storefront', key_type: 'publishable' }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['server_side']).to be(false)
    end

    it 'refuses to make an existing key server-side' do
      publishable = Spree::ApiKey.create!(name: 'API key 2', server_side: false, key_type: 'publishable', store: store)
      patch :update, params: { id: publishable.prefixed_id, server_side: true }, as: :json

      expect(response).to have_http_status(:forbidden)
      expect(publishable.reload).not_to be_server_side
    end

    it 'accepts the flag where it changes nothing' do
      server_side = Spree::ApiKey.create!(
        name: 'API key 3',
        key_type: 'publishable',
        server_side: true,
        store: store
      )
      patch :update, params: { id: server_side.prefixed_id, name: 'Renamed', server_side: true }, as: :json
      expect(response).to have_http_status(:ok)

      post :create, params: { name: 'Integration', key_type: 'secret', scopes: ['write_api_keys'], server_side: true }, as: :json
      expect(response).to have_http_status(:created)
    end

    it 'rejects a null flag' do
      post :create, params: { name: 'Storefront', key_type: 'publishable', server_side: nil }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'can turn server-side off' do
      publishable = Spree::ApiKey.create!(
        name: 'API key 4',
        key_type: 'publishable',
        server_side: true,
        store: store
      )
      patch :update, params: { id: publishable.prefixed_id, server_side: false }, as: :json

      expect(response).to have_http_status(:ok)
      expect(publishable.reload).not_to be_server_side
    end
  end

  describe 'POST #create — scope amplification guard' do
    # Authenticate as a secret key holding only `write_api_keys` so the
    # request passes the scope check for the `:api_keys`-scoped controller
    # but is bounded by what that key actually holds.
    let(:caller_key) do
      Spree::ApiKey.create!(
        name: 'API key 5',
        server_side: false,
        key_type: 'secret',
        store: store,
        scopes: ['write_api_keys']
      )
    end
    let(:headers) { { 'x-spree-api-key' => caller_key.plaintext_token } }

    it 'rejects minting a key with scopes beyond the caller\'s own' do
      expect {
        post :create, params: { name: 'escalated', key_type: 'secret', scopes: ['write_all'] }, as: :json
      }.not_to change { Spree::ApiKey.secret.count }

      expect(response).to have_http_status(:forbidden)
      expect(json_response['error']['details']['excess_scopes']).to include('write_all')
    end

    it 'allows minting a key with scopes the caller already holds' do
      post :create, params: { name: 'sibling', key_type: 'secret', scopes: ['write_api_keys'] }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['scopes']).to eq(['write_api_keys'])
    end

    it 'records where the request came from and tells store admins' do
      admin_user
      request.env['REMOTE_ADDR'] = '203.0.113.7'

      expect {
        post :create, params: { name: 'notified', key_type: 'secret', scopes: ['write_api_keys'] }, as: :json
      }.to have_enqueued_mail(Spree::ApiKeyMailer, :secret_key_created).with(store, anything, admin_user)

      expect(Spree::ApiKey.find_by_prefix_id!(json_response['id']).created_by_ip_address).to eq('203.0.113.7')
      expect(json_response['created_by_ip_address']).to eq('203.0.113.7')
    end

    it 'allows the implied read scope of a held write scope' do
      post :create, params: { name: 'reader', key_type: 'secret', scopes: ['read_api_keys'] }, as: :json

      expect(response).to have_http_status(:created)
    end

    context 'when the caller holds only write_settings' do
      # Key management no longer rides the settings scope — a settings key
      # cannot mint, revoke, or destroy credentials.
      let(:caller_key) do
        Spree::ApiKey.create!(
          name: 'API key 6',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: ['write_settings']
        )
      end

      it 'is denied with the api_keys required_scope' do
        post :create, params: { name: 'nope', key_type: 'secret', scopes: ['read_orders'] }, as: :json

        expect(response).to have_http_status(:forbidden)
        expect(json_response['error']['details']['required_scope']).to eq('write_api_keys')
      end
    end

    context 'when the caller holds write_all' do
      let(:caller_key) do
        Spree::ApiKey.create!(
          name: 'API key 7',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: ['write_all']
        )
      end

      it 'may mint any scope' do
        post :create, params: { name: 'broad', key_type: 'secret', scopes: ['write_orders'] }, as: :json

        expect(response).to have_http_status(:created)
        expect(json_response['scopes']).to eq(['write_orders'])
      end
    end

    context 'when authenticated as a JWT admin (super-user)' do
      let(:headers) { bearer_headers }

      it 'may grant any valid scope (bounded by CanCanCan, not scopes)' do
        post :create, params: { name: 'jwt-minted', key_type: 'secret', scopes: ['write_all'] }, as: :json

        expect(response).to have_http_status(:created)
        expect(json_response['scopes']).to eq(['write_all'])
      end
    end
  end

  describe 'GET #current' do
    # A read-only key that does NOT hold read_api_keys — introspecting the
    # key you authenticated with must work regardless of the api_keys scope.
    let(:caller_key) do
      Spree::ApiKey.create!(
        name: 'API key 8',
        server_side: false,
        key_type: 'secret',
        store: store,
        scopes: ['read_orders']
      )
    end
    let(:headers) { { 'x-spree-api-key' => caller_key.plaintext_token } }

    it 'returns the authenticating key with its live scopes' do
      get :current, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['token_prefix']).to eq(caller_key.token_prefix)
      expect(json_response['scopes']).to eq(['read_orders'])
    end

    it "blanks the creator's IP address without read_api_keys" do
      caller_key.update_column(:created_by_ip_address, '203.0.113.7')

      get :current, as: :json

      expect(response.body.scan('"created_by_ip_address"').size).to eq(1)
      expect(json_response['created_by_ip_address']).to be_nil

      openapi = YAML.load_file(Rails.root.join('../../../../docs/api-reference/admin.yaml'))
      errors = JSONSchemer.openapi(openapi).schema('ApiKey').validate(json_response).pluck('error')
      expect(errors).to be_empty
    end

    it "includes the creator's IP address with read_api_keys" do
      caller_key.update_columns(scopes: %w[read_api_keys], created_by_ip_address: '203.0.113.7')

      get :current, as: :json

      expect(json_response['created_by_ip_address']).to eq('203.0.113.7')
    end

    it 'reflects a server-side scope change (no read_api_keys needed)' do
      caller_key.update_column(:scopes, %w[read_orders write_products])

      get :current, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['scopes']).to eq(%w[read_orders write_products])
    end

    context 'when authenticated as a JWT admin (no single key)' do
      let(:headers) { { 'Authorization' => "Bearer #{admin_jwt_token}" } }

      it 'returns 404 — a JWT principal has no single key to describe' do
        get :current, as: :json

        expect(response).to have_http_status(:not_found)
      end
    end
  end

  describe 'PATCH #update' do
    let(:headers) { bearer_headers }
    let(:key) do
      Spree::ApiKey.create!(
        name: 'API key 9',
        server_side: false,
        key_type: 'secret',
        store: store,
        scopes: ['read_orders']
      )
    end

    it 'renames the key' do
      patch :update, params: { id: key.prefixed_id, name: 'Renamed key' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(key.reload.name).to eq('Renamed key')
    end

    it 'ignores scopes — they are fixed for the life of a key' do
      patch :update, params: { id: key.prefixed_id, name: 'Still read-only', scopes: ['write_all'] }, as: :json

      expect(response).to have_http_status(:ok)
      expect(key.reload.scopes).to eq(['read_orders'])
      expect(key.name).to eq('Still read-only')
    end

    it 'ignores key_type' do
      patch :update, params: { id: key.prefixed_id, name: 'No flip', key_type: 'publishable' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(key.reload.key_type).to eq('secret')
    end

    it 'makes an existing publishable key server-side' do
      publishable = Spree::ApiKey.create!(name: 'API key 10', server_side: false, key_type: 'publishable', store: store)
      patch :update, params: { id: publishable.prefixed_id, name: publishable.name, server_side: true }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['server_side']).to be(true)
      expect(publishable.reload).to be_server_side
    end

    it 'names who made a key server-side in the email' do
      publishable = Spree::ApiKey.create!(name: 'API key 11', server_side: false, key_type: 'publishable', store: store)
      # Every admin of the store is mailed; leave only the one making the change.
      Spree::RoleUser.where(user: [spree_admin_users(:admin), spree_admin_users(:other_admin)]).delete_all

      expect {
        patch :update, params: { id: publishable.prefixed_id, server_side: true }, as: :json
      }.to have_enqueued_mail(Spree::ApiKeyMailer, :server_side_key_enabled).
        with(store, hash_including('changed_by_name' => admin_user.actor_label), anything)
    end

    it 'sends no server-side email when a secret key gets the flag' do
      expect {
        patch :update, params: { id: key.prefixed_id, name: key.name, server_side: true }, as: :json
      }.not_to have_enqueued_mail(Spree::ApiKeyMailer, :server_side_key_enabled)

      expect(response).to have_http_status(:ok)
    end

    it 'ignores channel_id — the binding is fixed for the life of a key' do
      channel = Spree::Channel.create!(name: 'Channel 1', code: 'channel-1', store: store)
      patch :update, params: { id: key.prefixed_id, name: 'Unbound', channel_id: channel.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(key.reload.channel_id).to be_nil
    end
  end

  describe 'POST #create — channel binding' do
    let(:headers) { bearer_headers }
    let(:channel) { Spree::Channel.create!(name: 'Channel 2', store: store, code: 'wholesale') }

    it 'binds a publishable key to a channel via its prefixed ID' do
      post :create, params: { name: 'Wholesale storefront', key_type: 'publishable', channel_id: channel.prefixed_id }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['channel_id']).to eq(channel.prefixed_id)
      expect(Spree::ApiKey.find_by_prefix_id(json_response['id']).channel).to eq(channel)
    end

    it 'rejects a channel belonging to another store' do
      other = Spree::Channel.create!(name: 'Channel 3', code: 'channel-3', store: spree_stores(:other))

      post :create, params: { name: 'Cross-store', key_type: 'publishable', channel_id: other.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(Spree::ApiKey.where(channel: other)).to be_empty
    end

    it 'rejects a channel on a secret key' do
      post :create, params: { name: 'Secret bound', key_type: 'secret', scopes: ['read_orders'], channel_id: channel.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe 'POST #create — server-side keys' do
    let(:headers) { bearer_headers }

    it 'creates a server-side publishable key' do
      post :create, params: { name: 'Storefront server', key_type: 'publishable', server_side: true }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['server_side']).to be(true)
      expect(Spree::ApiKey.find_by_prefix_id(json_response['id'])).to be_server_side
    end

    it 'makes a new publishable key server-side by default' do
      post :create, params: { name: 'Storefront', key_type: 'publishable' }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['server_side']).to be(true)
    end

    it 'creates a browser key when asked' do
      post :create, params: { name: 'Browser storefront', key_type: 'publishable', server_side: false }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['server_side']).to be(false)
    end
  end
end
