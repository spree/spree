require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::AllowedOriginsController, type: :controller do
  render_views

  include_context 'API v3 Admin'

  before { request.headers.merge!(api_key_headers) }

  # An allowed origin may call the cookie-authenticated refresh endpoint from
  # a browser and read back any admin's access token, so the list is managed
  # like a credential — a settings key must not be enough.
  describe 'POST #create' do
    subject { post :create, params: { origin: 'https://attacker.example' }, as: :json }

    context 'with a settings key' do
      let(:secret_api_key) do
        Spree::ApiKey.create!(
          name: 'API key 1',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: %w[write_settings]
        )
      end

      it 'is denied' do
        expect { subject }.not_to change(Spree::AllowedOrigin, :count)
        expect(response).to have_http_status(:forbidden)
        expect(json_response['error']['details']['required_scope']).to eq('write_api_keys')
      end
    end

    # Keys minted with the API keys permission stay within the caller's own
    # permissions; an origin reaches every admin's session, so it does not.
    context 'with an api keys key' do
      let(:secret_api_key) do
        Spree::ApiKey.create!(
          name: 'API key 2',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: %w[write_api_keys]
        )
      end

      it 'is denied' do
        expect { subject }.not_to change(Spree::AllowedOrigin, :count)
        expect(response).to have_http_status(:forbidden)
      end

      it 'can still remove an origin' do
        origin = Spree::AllowedOrigin.create!(store: store, origin: 'https://old.example')

        delete :destroy, params: { id: origin.prefixed_id }, as: :json

        expect(response).to have_http_status(:no_content)
      end
    end

    context 'with an unrestricted key' do
      let(:secret_api_key) do
        Spree::ApiKey.create!(
          name: 'API key 3',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: %w[write_all]
        )
      end

      it 'creates the origin' do
        expect { subject }.to change(Spree::AllowedOrigin, :count).by(1)
        expect(response).to have_http_status(:created)
      end
    end

    context 'as a staff member who manages API keys without the admin role' do
      before { request.headers.merge!('Authorization' => "Bearer #{admin_jwt_token}") }

      let(:api_key_headers) { {} }
      let(:admin_user) do
        Spree.admin_user_class.create!(email: 'staffer@example.com', password: 'secret123').tap do |user|
          Spree::RoleUser.create!(
            user: user,
            role: Spree::Role.create!(name: 'Developers', resource: store, permissions: %w[write_api_keys])
          )
        end
      end

      it 'is denied' do
        expect { subject }.not_to change(Spree::AllowedOrigin, :count)
        expect(response).to have_http_status(:forbidden)
      end
    end

    context 'as a store admin' do
      before { request.headers.merge!('Authorization' => "Bearer #{admin_jwt_token}") }

      let(:api_key_headers) { {} }

      it 'creates the origin' do
        expect { subject }.to change(Spree::AllowedOrigin, :count).by(1)
        expect(response).to have_http_status(:created)
      end
    end
  end
end
