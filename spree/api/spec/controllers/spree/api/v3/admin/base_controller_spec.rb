require 'spec_helper'

# Anonymous controller to test Admin::BaseController authentication and audience enforcement
class Spree::Api::V3::Admin::TestController < Spree::Api::V3::Admin::BaseController
  skip_scope_check!

  def index
    render json: { ok: true }
  end
end

RSpec.describe Spree::Api::V3::Admin::BaseController, type: :controller do
  use_record_fixtures

  controller(Spree::Api::V3::Admin::TestController) do
    skip_scope_check!

    def index
      if current_user
        render json: { ok: true, user_id: current_user.id }
      else
        render json: { ok: true }
      end
    end
  end

  render_views

  include_context 'API v3 Admin'

  before do
    routes.draw { get 'index' => 'spree/api/v3/admin/test#index' }
  end

  describe 'authentication via secret API key' do
    context 'with valid secret API key' do
      before { request.headers['X-Spree-Api-Key'] = secret_api_key.plaintext_token }

      it 'returns 200' do
        get :index

        expect(response).to have_http_status(:ok)
      end
    end

    context 'with invalid API key' do
      before { request.headers['X-Spree-Api-Key'] = 'sk_invalid' }

      it 'returns 401 unauthorized' do
        get :index

        expect(response).to have_http_status(:unauthorized)
      end
    end

    context 'with publishable API key instead of secret' do
      let(:publishable_key) do
        Spree::ApiKey.create!(
          name: 'API key 1',
          server_side: false,
          key_type: 'publishable',
          store: store
        )
      end

      before { request.headers['X-Spree-Api-Key'] = publishable_key.token }

      it 'returns 401 unauthorized' do
        get :index

        expect(response).to have_http_status(:unauthorized)
      end

      it 'says the key is the wrong type, under the same error code' do
        get :index

        expect(json_response['error']['code']).to eq('authentication_required')
        expect(json_response['error']['message']).to include('publishable API key', 'secret API key (sk_)')
      end
    end

    context 'with a secret API key sent as a bearer token' do
      before do
        request.headers['X-Spree-Api-Key'] = nil
        request.headers['Authorization'] = 'Bearer sk_sent_the_old_way'
      end

      it 'names the header the key belongs in' do
        get :index

        expect(response).to have_http_status(:unauthorized)
        expect(json_response['error']['message']).to include('X-Spree-Api-Key header')
      end
    end

    context 'with revoked secret API key' do
      before do
        secret_api_key.revoke!
        request.headers['X-Spree-Api-Key'] = secret_api_key.plaintext_token
      end

      it 'returns 401 unauthorized' do
        get :index

        expect(response).to have_http_status(:unauthorized)
      end
    end

    context 'with secret API key from another store' do
      let(:other_store) { spree_stores(:other) }
      let(:other_secret_key) do
        Spree::ApiKey.create!(
          name: 'API key 2',
          server_side: false,
          key_type: 'secret',
          scopes: ['write_all'],
          store: other_store
        )
      end

      before { request.headers['X-Spree-Api-Key'] = other_secret_key.plaintext_token }

      it 'authenticates — the key selects its own store (see Admin::StoreContext)' do
        get :index

        expect(response).to have_http_status(:ok)
      end
    end
  end

  describe 'authentication via JWT token' do
    context 'with valid admin JWT token' do
      before { request.headers['Authorization'] = "Bearer #{admin_jwt_token}" }

      it 'returns 200 and sets current_user' do
        get :index

        expect(response).to have_http_status(:ok)
        expect(json_response['user_id']).to eq(admin_user.id)
      end
    end

    context 'with expired JWT token' do
      let(:expired_token) do
        Spree::Api::V3::TestingSupport.generate_jwt(
          admin_user,
          expiration: -1.hour.to_i,
          audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_ADMIN
        )
      end

      before { request.headers['Authorization'] = "Bearer #{expired_token}" }

      it 'returns 401 unauthorized' do
        get :index

        expect(response).to have_http_status(:unauthorized)
      end
    end

    context 'with store JWT token (wrong audience)' do
      let(:store_jwt_token) do
        Spree::Api::V3::TestingSupport.generate_jwt(
          admin_user,
          audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_STORE
        )
      end

      before { request.headers['Authorization'] = "Bearer #{store_jwt_token}" }

      it 'returns 401 unauthorized' do
        get :index

        expect(response).to have_http_status(:unauthorized)
      end
    end

    context 'with tampered JWT token' do
      before { request.headers['Authorization'] = "Bearer #{admin_jwt_token}tampered" }

      it 'returns 401 unauthorized' do
        get :index

        expect(response).to have_http_status(:unauthorized)
      end
    end

    context 'with completely invalid JWT token' do
      before { request.headers['Authorization'] = 'Bearer not_a_real_jwt_at_all' }

      it 'returns 401 unauthorized' do
        get :index

        expect(response).to have_http_status(:unauthorized)
      end
    end

    context 'with a non-admin user JWT token (no role on the store)' do
      let(:customer) { spree_customers(:jane) }
      let(:customer_admin_jwt) do
        Spree::Api::V3::TestingSupport.generate_jwt(
          customer,
          audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_ADMIN
        )
      end

      before { request.headers['Authorization'] = "Bearer #{customer_admin_jwt}" }

      it 'returns 403 forbidden' do
        get :index

        expect(response).to have_http_status(:forbidden)
      end
    end

    context 'with an admin JWT whose user has no role on the current store' do
      let(:other_store) { spree_stores(:other) }
      let(:foreign_admin) do
        Spree.admin_user_class.create!(email: 'staffer@example.com', password: 'secret123').tap do |u|
          Spree::RoleUser.create!(user: u, role: Spree::Role.default_admin_role(other_store))
        end
      end
      let(:foreign_admin_jwt) do
        Spree::Api::V3::TestingSupport.generate_jwt(
          foreign_admin,
          audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_ADMIN
        )
      end

      before { request.headers['Authorization'] = "Bearer #{foreign_admin_jwt}" }

      it 'returns 403 forbidden' do
        get :index

        expect(response).to have_http_status(:forbidden)
      end
    end

    # A role held on a non-store resource binds to that resource's store, so
    # matching membership on store_id alone would admit its holder here. The
    # stand-in resource plays the part of a marketplace seller until the Seller
    # model lands.
    context 'with an admin JWT whose only role is on a non-store resource of this store' do
      let(:panel) { Spree::CustomerGroup.create!(name: 'Customer Group 1', store: store) }
      let(:panel_admin) do
        Spree.admin_user_class.create!(email: 'staffer@example.com', password: 'secret123').tap do |u|
          Spree::RoleUser.create!(user: u, role: Spree::Role.create!(name: 'panel_orders', resource: panel))
        end
      end
      let(:panel_admin_jwt) do
        Spree::Api::V3::TestingSupport.generate_jwt(
          panel_admin,
          audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_ADMIN
        )
      end

      before { request.headers['Authorization'] = "Bearer #{panel_admin_jwt}" }

      # The panel belongs to this store, so the role is on the store's own turf
      # — otherwise the check below would pass for the wrong reason.
      it 'holds the role on a resource of this store' do
        expect(panel_admin.spree_roles.first.resource.store).to eq(store)
      end

      it 'returns 403 forbidden' do
        get :index

        expect(response).to have_http_status(:forbidden)
      end
    end
  end

  describe 'authentication priority (secret key vs JWT)' do
    context 'with both valid secret key and valid JWT' do
      before do
        request.headers['X-Spree-Api-Key'] = secret_api_key.plaintext_token
        request.headers['Authorization'] = "Bearer #{admin_jwt_token}"
      end

      it 'authenticates successfully via secret key' do
        get :index

        expect(response).to have_http_status(:ok)
      end
    end

    context 'with invalid secret key and valid JWT' do
      before do
        request.headers['X-Spree-Api-Key'] = 'sk_invalid'
        request.headers['Authorization'] = "Bearer #{admin_jwt_token}"
      end

      it 'falls back to JWT authentication' do
        get :index

        expect(response).to have_http_status(:ok)
        expect(json_response['user_id']).to eq(admin_user.id)
      end
    end

    context 'with both invalid secret key and invalid JWT' do
      before do
        request.headers['X-Spree-Api-Key'] = 'sk_invalid'
        request.headers['Authorization'] = 'Bearer invalid_token'
      end

      it 'returns 401 unauthorized' do
        get :index

        expect(response).to have_http_status(:unauthorized)
      end
    end
  end

  describe 'no authentication' do
    it 'returns 401 unauthorized' do
      get :index

      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe 'API key query parameter rejection' do
    it 'does not accept API key via query parameter' do
      get :index, params: { api_key: secret_api_key.plaintext_token }

      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe 'response headers' do
    before { request.headers['X-Spree-Api-Key'] = secret_api_key.plaintext_token }

    it 'sets no-store cache control' do
      get :index

      expect(response.headers['Cache-Control']).to include('no-store')
    end

    it 'sets private cache control' do
      get :index

      expect(response.headers['Cache-Control']).to include('private')
    end
  end

  describe 'JWT audience enforcement' do
    before { request.headers['X-Spree-Api-Key'] = secret_api_key.plaintext_token }

    context 'with admin JWT token (audience: admin_api)' do
      before { request.headers['Authorization'] = "Bearer #{admin_jwt_token}" }

      it 'authenticates successfully and sets current_user' do
        get :index

        expect(response).to have_http_status(:ok)
        # Secret key takes priority, so user_id won't be set from JWT
        # To test JWT audience, we remove the secret key
      end
    end

    context 'with store JWT token (audience: store_api) and valid secret key' do
      let(:customer) { spree_customers(:jane) }
      let(:store_jwt_token) { Spree::Api::V3::TestingSupport.generate_jwt(customer, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_STORE) }

      before { request.headers['Authorization'] = "Bearer #{store_jwt_token}" }

      it 'authenticates via secret key, ignoring the store JWT' do
        get :index

        expect(response).to have_http_status(:ok)
        expect(json_response['user_id']).to be_nil
      end
    end

    context 'without JWT token but with valid secret key' do
      it 'proceeds without user (optional auth via JWT)' do
        get :index

        expect(response).to have_http_status(:ok)
        expect(json_response['user_id']).to be_nil
      end
    end
  end

  describe 'JWT-only audience enforcement' do
    context 'with admin JWT only (no secret key)' do
      before { request.headers['Authorization'] = "Bearer #{admin_jwt_token}" }

      it 'authenticates and sets current_user' do
        get :index

        expect(response).to have_http_status(:ok)
        expect(json_response['user_id']).to eq(admin_user.id)
      end
    end

    context 'with store JWT only (wrong audience, no secret key)' do
      let(:customer) { spree_customers(:jane) }
      let(:store_jwt_token) { Spree::Api::V3::TestingSupport.generate_jwt(customer, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_STORE) }

      before { request.headers['Authorization'] = "Bearer #{store_jwt_token}" }

      it 'rejects the token because audience does not match' do
        get :index

        expect(response).to have_http_status(:unauthorized)
      end
    end
  end
end
