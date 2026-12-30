require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::AuthController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Store'

  before do
    request.headers['X-Spree-Api-Key'] = api_key.token
  end

  describe 'POST #create (login)' do
    let!(:existing_user) do
      create_customer(email: 'customer1@example.com', password: 'password123', password_confirmation: 'password123')
    end

    it 'authenticates with email and password' do
      post :create, params: { provider: 'email', email: existing_user.email, password: 'password123' }

      expect(response).to have_http_status(:ok)
      expect(json_response['token']).to be_present
    end

    it 'returns a refresh token on login' do
      post :create, params: { provider: 'email', email: existing_user.email, password: 'password123' }

      expect(response).to have_http_status(:ok)
      expect(json_response['refresh_token']).to be_present
    end

    it 'creates a RefreshToken record' do
      expect {
        post :create, params: { provider: 'email', email: existing_user.email, password: 'password123' }
      }.to change(Spree::RefreshToken, :count).by(1)
    end

    it 'returns user data on successful login' do
      post :create, params: { provider: 'email', email: existing_user.email, password: 'password123' }

      expect(json_response['user']).to be_present
      expect(json_response['user']['email']).to eq(existing_user.email)
    end

    # Customers belong to a store: another store's account with this email
    # does not sign in here.
    it "refuses another store's customer" do
      other = create_customer(
        store: spree_stores(:other),
        email: 'ada@example.com',
        password: 'password123',
        password_confirmation: 'password123'
      )

      post :create, params: { provider: 'email', email: other.email, password: 'password123' }

      expect(response).to have_http_status(:unauthorized)
    end

    context 'invalid credentials' do
      it 'returns unauthorized for wrong password' do
        post :create, params: { provider: 'email', email: existing_user.email, password: 'wrong' }

        expect(response).to have_http_status(:unauthorized)
        expect(json_response['error']['code']).to eq('authentication_failed')
      end

      it 'returns unauthorized for non-existent email' do
        post :create, params: { provider: 'email', email: 'nonexistent@example.com', password: 'password123' }

        expect(response).to have_http_status(:unauthorized)
        expect(json_response['error']['code']).to eq('authentication_failed')
      end

      it 'returns unauthorized for missing email' do
        post :create, params: { provider: 'email', password: 'password123' }

        expect(response).to have_http_status(:unauthorized)
      end

      it 'returns unauthorized for missing password' do
        post :create, params: { provider: 'email', email: existing_user.email }

        expect(response).to have_http_status(:unauthorized)
      end

      it 'does not create a RefreshToken on failure' do
        expect {
          post :create, params: { provider: 'email', email: existing_user.email, password: 'wrong' }
        }.not_to change(Spree::RefreshToken, :count)
      end
    end

    context 'when the store requires a confirmed email' do
      before do
        stub_store_preferences(require_customer_email_confirmation: true, customer_email_confirmation_required_since: 1.day.ago.iso8601(6))
      end

      def sign_in(password: 'secret123')
        post :create, params: { email: user.email, password: password }
        json_response.dig('error', 'code')
      end

      it 'refuses a new customer until they confirm it' do
        expect(sign_in).to eq('email_confirmation_required')
        expect(response).to have_http_status(:forbidden)
        expect(Spree::RefreshToken.where(user: user)).to be_empty

        user.update!(email_confirmed_at: Time.current)

        expect(sign_in).to be_nil
        expect(json_response['token']).to be_present
      end

      it 'does not tell someone without the password' do
        expect(sign_in(password: 'wrong')).to eq('authentication_failed')
      end

      it 'lets in a customer from before the store required it' do
        user.update!(created_at: 2.days.ago)

        expect(sign_in).to be_nil
      end
    end

    context 'without API key' do
      before { request.headers['X-Spree-Api-Key'] = nil }

      it 'returns unauthorized' do
        post :create, params: { provider: 'email', email: existing_user.email, password: 'password123' }

        expect(response).to have_http_status(:unauthorized)
      end
    end

    context 'with a custom identity provider' do
      let(:strategy_class) do
        Class.new(Spree::Authentication::Strategies::BaseStrategy) do
          def provider
            'external_idp'
          end

          def authenticate
            token = params[:token]
            return failure('invalid_token') if token != 'valid-jwt'

            user = find_or_create_user_from_oauth(
              provider: 'external_idp',
              uid:      'idp-user-1',
              info:     { email: 'sso@example.com', first_name: 'Alice' }
            )
            success(user)
          end
        end
      end

      around do |example|
        Spree.store_authentication_strategies.add(:external_idp, strategy_class)
        example.run
      ensure
        Spree.store_authentication_strategies.remove(:external_idp)
      end

      it 'dispatches to the registered strategy and returns a Spree JWT' do
        post :create, params: { provider: 'external_idp', token: 'valid-jwt' }

        expect(response).to have_http_status(:ok)
        expect(json_response['token']).to be_present
        expect(json_response['refresh_token']).to be_present
        expect(json_response['user']['email']).to eq('sso@example.com')
      end

      it 'leaves confirming the email to the provider' do
        stub_store_preferences(require_customer_email_confirmation: true)
        strategy_class.undef_method(:provider)
        post :create, params: { provider: 'external_idp', token: 'valid-jwt' }

        expect(json_response['token']).to be_present
      end

      it 'creates a UserIdentity mapping on first login' do
        expect {
          post :create, params: { provider: 'external_idp', token: 'valid-jwt' }
        }.to change(Spree::UserIdentity, :count).by(1)

        identity = Spree::UserIdentity.last
        expect(identity.provider).to eq('external_idp')
        expect(identity.uid).to eq('idp-user-1')
      end

      it 'reuses the existing user on subsequent logins' do
        post :create, params: { provider: 'external_idp', token: 'valid-jwt' }
        first_user_id = json_response['user']['id']

        expect {
          post :create, params: { provider: 'external_idp', token: 'valid-jwt' }
        }.not_to change(Spree.customer_class, :count)

        expect(json_response['user']['id']).to eq(first_user_id)
      end

      it 'returns unauthorized when the strategy fails' do
        post :create, params: { provider: 'external_idp', token: 'bad-jwt' }

        expect(response).to have_http_status(:unauthorized)
        expect(json_response['error']['code']).to eq('authentication_failed')
        expect(json_response['error']['message']).to eq('invalid_token')
      end

      it 'does not create a RefreshToken when the strategy fails' do
        expect {
          post :create, params: { provider: 'external_idp', token: 'bad-jwt' }
        }.not_to change(Spree::RefreshToken, :count)
      end
    end

    context 'with an unregistered provider' do
      it 'returns bad_request' do
        post :create, params: { provider: 'nope', token: 'whatever' }

        expect(response).to have_http_status(:bad_request)
        expect(json_response['error']['code']).to eq('invalid_provider')
      end

      # A parameter sent as `name[]=x` or `name[k]=x` arrives as an Array or a Hash, not a string.
      it 'returns bad_request for a provider sent as an array' do
        post :create, params: { provider: ['email'], email: existing_user.email, password: 'password123' }

        expect(response).to have_http_status(:bad_request)
        expect(json_response['error']['code']).to eq('invalid_provider')
      end
    end
  end

  describe 'POST #refresh' do
    let!(:existing_user) do
      create_customer(email: 'customer3@example.com', password: 'password123', password_confirmation: 'password123')
    end
    let!(:refresh_token) do
      Spree::RefreshToken.create!(
        audience: 'store_api',
        expires_at: Spree::RefreshToken.default_expiry.from_now,
        user: existing_user
      )
    end

    it 'returns a new access token and rotated refresh token' do
      post :refresh, params: { refresh_token: refresh_token.token }

      expect(response).to have_http_status(:ok)
      expect(json_response['token']).to be_present
      expect(json_response['refresh_token']).to be_present
      # Refresh token should be rotated (different from original)
      expect(json_response['refresh_token']).not_to eq(refresh_token.token)
    end

    it 'returns user data' do
      post :refresh, params: { refresh_token: refresh_token.token }

      expect(json_response['user']).to be_present
      expect(json_response['user']['email']).to eq(existing_user.email)
    end

    it 'destroys the old refresh token' do
      post :refresh, params: { refresh_token: refresh_token.token }

      expect(Spree::RefreshToken.find_by(id: refresh_token.id)).to be_nil
    end

    it 'creates a new refresh token' do
      expect {
        post :refresh, params: { refresh_token: refresh_token.token }
      }.not_to change(Spree::RefreshToken, :count) # one destroyed, one created
    end

    it "refuses a refresh token of another store's customer" do
      other_token = Spree::RefreshToken.create!(
        audience: 'store_api',
        expires_at: Spree::RefreshToken.default_expiry.from_now,
        user: create_customer(email: 'customer4@example.com', store: spree_stores(:other))
      )

      post :refresh, params: { refresh_token: other_token.token }

      expect(response).to have_http_status(:unauthorized)
    end

    context 'without refresh_token param' do
      it 'returns unauthorized' do
        post :refresh

        expect(response).to have_http_status(:unauthorized)
        expect(json_response['error']['code']).to eq('invalid_refresh_token')
      end

      it 'returns unauthorized for a refresh token sent as a hash' do
        post :refresh, params: { refresh_token: { a: 'x' } }

        expect(response).to have_http_status(:unauthorized)
        expect(json_response['error']['code']).to eq('invalid_refresh_token')
      end
    end

    context 'with invalid refresh token' do
      it 'returns unauthorized' do
        post :refresh, params: { refresh_token: 'invalid_token' }

        expect(response).to have_http_status(:unauthorized)
        expect(json_response['error']['code']).to eq('invalid_refresh_token')
      end
    end

    context 'with expired refresh token' do
      before { refresh_token.update_column(:expires_at, 1.day.ago) }

      it 'returns unauthorized' do
        post :refresh, params: { refresh_token: refresh_token.token }

        expect(response).to have_http_status(:unauthorized)
        expect(json_response['error']['code']).to eq('invalid_refresh_token')
      end
    end
  end

  describe 'POST #logout' do
    let!(:existing_user) do
      create_customer(email: 'customer5@example.com', password: 'password123', password_confirmation: 'password123')
    end
    let!(:refresh_token) do
      Spree::RefreshToken.create!(
        audience: 'store_api',
        expires_at: Spree::RefreshToken.default_expiry.from_now,
        user: existing_user
      )
    end

    it 'revokes the refresh token, which is the only credential it needs' do
      expect {
        post :logout, params: { refresh_token: refresh_token.token }
      }.to change(Spree::RefreshToken, :count).by(-1)

      expect(response).to have_http_status(:no_content)
    end

    it 'succeeds even with invalid refresh token' do
      post :logout, params: { refresh_token: 'nonexistent' }

      expect(response).to have_http_status(:no_content)
    end

    it 'leaves a token minted for another surface alone' do
      admin_token = Spree::RefreshToken.create!(
        user: spree_admin_users(:admin), audience: 'admin_api', expires_at: Spree::RefreshToken.default_expiry.from_now
      )

      expect {
        post :logout, params: { refresh_token: admin_token.token }
      }.not_to change(Spree::RefreshToken, :count)

      expect(response).to have_http_status(:no_content)
      expect(admin_token.reload).to be_present
    end

    it 'succeeds without refresh token param' do
      post :logout

      expect(response).to have_http_status(:no_content)
    end

    it 'succeeds with a refresh token sent as a hash, revoking nothing' do
      expect {
        post :logout, params: { refresh_token: { a: 'x' } }
      }.not_to change(Spree::RefreshToken, :count)

      expect(response).to have_http_status(:no_content)
    end
  end
end
