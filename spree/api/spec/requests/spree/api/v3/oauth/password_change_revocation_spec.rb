require 'spec_helper'

# Changing a password is how someone takes their account back. An app
# connected with the old one must lose its access too, as it does when the
# account is deactivated.
RSpec.describe 'OAuth access after a password change', type: :request do
  use_record_fixtures

  let(:store) { @default_store }
  let(:password) { 'Passw0rd!secret' }
  let(:new_password) { 'N3w-passw0rd!secret' }
  let(:application) do
    store.oauth_applications.create!(name: 'Claude', redirect_uri: 'https://example.test/cb', confidential: false)
  end

  def connect(owner)
    token = Spree::OauthAccessToken.create!(application: application, resource_owner: owner, scopes: 'read_products',
                                            expires_in: 3600, resource: "#{Spree::Api::Oauth.application_origin}/api/v3/admin")
    grant = Spree::OauthAccessGrant.create!(application: application, resource_owner: owner, scopes: 'read_products',
                                            expires_in: 600, redirect_uri: application.redirect_uri)
    [token, grant]
  end

  shared_examples 'revokes every app' do
    it 'revokes its access tokens and grants' do
      token, grant = connect(owner)
      other_token, = connect(bystander)

      change_password

      expect(response).to have_http_status(:ok)
      expect(token.reload).to be_revoked
      expect(grant.reload).to be_revoked
      expect(other_token.reload).not_to be_revoked
    end
  end

  describe 'a customer' do
    include_context 'API v3 Store'

    let(:owner) do
      Spree.customer_class.create!(
        email: 'customer1@example.com',
        first_name: 'Jane',
        last_name: 'Doe',
        password: password,
        password_confirmation: password
      )
    end
    let(:bystander) { spree_customers(:jane) }

    context 'changing it in their account' do
      def change_password
        jwt = Spree::Api::V3::TestingSupport.generate_jwt(owner)
        patch '/api/v3/store/customers/me',
              params: { password: new_password, password_confirmation: new_password, current_password: password },
              headers: api_key_headers.merge('Authorization' => "Bearer #{jwt}"), as: :json
      end

      it_behaves_like 'revokes every app'

      it 'leaves apps alone when the password is not changed' do
        token, = connect(owner)
        jwt = Spree::Api::V3::TestingSupport.generate_jwt(owner)

        patch '/api/v3/store/customers/me', params: { first_name: 'Ada' },
                                            headers: api_key_headers.merge('Authorization' => "Bearer #{jwt}"), as: :json

        expect(response).to have_http_status(:ok)
        expect(token.reload).not_to be_revoked
      end
    end

    context 'resetting it' do
      def change_password
        patch "/api/v3/store/password_resets/#{owner.generate_token_for(:password_reset)}",
              params: { password: new_password, password_confirmation: new_password },
              headers: api_key_headers, as: :json
      end

      it_behaves_like 'revokes every app'
    end
  end

  describe 'a staff member' do
    include_context 'API v3 Admin'

    let(:owner) do
      Spree.admin_user_class.create!(
        email: 'admin1@example.com',
        first_name: 'Ada',
        last_name: 'Admin',
        password: password,
        password_confirmation: password
      ).tap { |admin| Spree::RoleUser.create!(user: admin, role: Spree::Role.default_admin_role) }
    end
    let(:bystander) { spree_admin_users(:admin) }

    context 'resetting it' do
      def change_password
        patch "/api/v3/admin/auth/password_resets/#{owner.generate_token_for(:password_reset)}",
              params: { password: new_password, password_confirmation: new_password },
              headers: api_key_headers
      end

      it_behaves_like 'revokes every app'
    end

    describe 'connecting an app from a session signed in before the change' do
      let(:owner) do
        Spree.admin_user_class.create!(
          email: 'admin2@example.com',
          first_name: 'Ada',
          last_name: 'Admin',
          password: password,
          password_confirmation: password
        ).tap { |admin| Spree::RoleUser.create!(user: admin, role: Spree::Role.default_admin_role) }.tap do |user|
          role = Spree::Role.create!(
            name: "agents-#{SecureRandom.hex(4)}",
            permissions: %w[write_oauth_applications read_products],
            resource: store
          )
          Spree::RoleUser.create!(user: user, role: role)
        end
      end

      def consent(jwt)
        verifier = 'v' * 64
        post '/api/v3/admin/oauth/authorize',
             params: { client_id: application.uid, redirect_uri: application.redirect_uri, response_type: 'code',
                       scope: 'read_products',
                       code_challenge: Base64.urlsafe_encode64(Digest::SHA256.digest(verifier), padding: false),
                       code_challenge_method: 'S256' },
             headers: { 'Authorization' => "Bearer #{jwt}" }
      end

      def admin_jwt
        Spree::Api::V3::TestingSupport.generate_jwt(owner, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_ADMIN)
      end

      before { host! 'localhost:3000' }

      it 'is refused, and grants nothing' do
        jwt = admin_jwt
        owner.update!(password: new_password, password_confirmation: new_password)

        expect { consent(jwt) }.not_to change(Spree::OauthAccessGrant, :count)
        expect(response).to have_http_status(:unauthorized)
        expect(response.parsed_body.dig('error', 'message')).to include('password changed')
      end

      it 'is allowed from a session signed in after it' do
        owner.update!(password: new_password, password_confirmation: new_password)

        expect { consent(admin_jwt) }.to change(Spree::OauthAccessGrant, :count).by(1)
        expect(response).to have_http_status(:ok)
      end

      # Both changes fall in one second, which a sign-in time in whole
      # seconds could not tell apart.
      it 'is refused from a session signed in between two changes in the same second' do
        second = Time.current.change(usec: 0)
        travel_to(second + 0.1, with_usec: true)
        owner.update!(password: new_password, password_confirmation: new_password)
        jwt = admin_jwt
        travel_to(second + 0.9, with_usec: true)
        owner.update!(password: password, password_confirmation: password)

        consent(jwt)

        expect(response).to have_http_status(:unauthorized)
      end

      it 'is refused from a session that names no password' do
        owner.update!(password: new_password, password_confirmation: new_password)
        secret = Spree::Api::Config[:jwt_secret_key].presence || Rails.application.credentials.jwt_secret_key ||
                 ENV['JWT_SECRET_KEY'] || Rails.application.secret_key_base
        payload = JWT.decode(admin_jwt, secret, true, algorithm: 'HS256', verify_aud: false).first.except('pwv')

        consent(JWT.encode(payload, secret, 'HS256'))

        expect(response).to have_http_status(:unauthorized)
        expect(response.parsed_body.dig('error', 'message')).to include('password changed')
      end

      it 'is refused from an app whose token the change revoked' do
        token = Spree::OauthAccessToken.create!(
          application: application, resource_owner: owner, scopes: 'write_oauth_applications read_products',
          expires_in: 3600, resource: "#{Spree::Api::Oauth.application_origin}/api/v3/admin"
        )
        owner.update!(password: new_password, password_confirmation: new_password)

        consent(token.plaintext_token)

        expect(response).to have_http_status(:unauthorized)
      end
    end

    it 'answers a sign-in whose password changed before its session started with 401' do
      allow(Spree::RefreshToken).to receive(:create_for).and_raise(Spree::RefreshToken::CredentialsChanged)

      post '/api/v3/admin/auth/login', params: { email: owner.email, password: password }

      expect(response).to have_http_status(:unauthorized)
      expect(response.parsed_body.dig('error', 'code')).to eq('authentication_failed')
    end

    it 'records when the password changed' do
      freeze_time do
        owner.update!(password: new_password, password_confirmation: new_password)

        expect(owner.reload.password_changed_at).to eq(Time.current)
      end
    end

    it 'loses every session and app when the password is changed anywhere else' do
      token, grant = connect(owner)
      Spree::RefreshToken.create_for(owner, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_ADMIN)

      owner.update!(password: new_password, password_confirmation: new_password)

      expect(token.reload).to be_revoked
      expect(grant.reload).to be_revoked
      expect(Spree::RefreshToken.where(user: owner)).to be_empty
    end
  end
end
