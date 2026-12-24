require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::ChannelController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Store'

  let!(:wholesale) do
    Spree::Channel.create!(
      store: store,
      code: 'wholesale',
      name: 'Wholesale',
      preferred_storefront_access: 'login_required',
      preferred_guest_checkout: false
    )
  end

  before { request.headers['X-Spree-Api-Key'] = api_key.token }

  describe 'GET #show' do
    it 'returns the store default channel with resolved posture when no channel is requested' do
      get :show

      expect(response).to have_http_status(:ok)
      expect(json_response['id']).to eq(store.default_channel.prefixed_id)
      expect(json_response['default']).to be true
      expect(json_response['storefront_access']).to eq('public')
      expect(json_response['guest_checkout']).to be true
    end

    it 'returns the header-resolved channel with resolved posture for a guest' do
      request.headers['X-Spree-Channel'] = wholesale.code

      get :show

      expect(response).to have_http_status(:ok)
      expect(json_response['id']).to eq(wholesale.prefixed_id)
      expect(json_response['code']).to eq('wholesale')
      expect(json_response['default']).to be false
      expect(json_response['storefront_access']).to eq('login_required')
      expect(json_response['guest_checkout']).to be false
    end

    it 'returns the key-bound channel without any header' do
      bound_key = Spree::ApiKey.create!(
        name: 'API key 1',
        server_side: false,
        key_type: 'publishable',
        store: store,
        channel: wholesale
      )
      request.headers['X-Spree-Api-Key'] = bound_key.token

      get :show

      expect(response).to have_http_status(:ok)
      expect(json_response['id']).to eq(wholesale.prefixed_id)
    end

    context 'when the request store is not the default store' do
      let!(:default_store) do
        @default_store || Spree::Store.create!(
          name: 'Other Store 1',
          code: 'other-1',
          url: 'other1.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP',
          default: true
        )
      end
      let(:store) { spree_stores(:other) }

      it 'falls back to the request store default channel, not the global default store channel' do
        get :show

        expect(response).to have_http_status(:ok)
        expect(json_response['id']).to eq(store.default_channel.prefixed_id)
        expect(json_response['id']).not_to eq(default_store.default_channel.prefixed_id)
      end
    end
  end
end
