require 'spec_helper'

# Changing a password is how someone takes their account back. An app
# connected with the old one must lose its access too, as it does when the
# account is deactivated.
RSpec.describe 'OAuth access after a password change', type: :request do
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

    let(:owner) { create(:user, password: password, password_confirmation: password) }
    let(:bystander) { create(:user) }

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

    let(:owner) { create(:admin_user, password: password, password_confirmation: password) }
    let(:bystander) { create(:admin_user) }

    context 'resetting it' do
      def change_password
        patch "/api/v3/admin/auth/password_resets/#{owner.generate_token_for(:password_reset)}",
              params: { password: new_password, password_confirmation: new_password },
              headers: api_key_headers
      end

      it_behaves_like 'revokes every app'
    end

    it 'loses access when the password is changed anywhere else' do
      token, grant = connect(owner)

      owner.update!(password: new_password, password_confirmation: new_password)

      expect(token.reload).to be_revoked
      expect(grant.reload).to be_revoked
    end
  end
end
