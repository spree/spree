require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::PasswordResetsController, type: :controller do
  render_views

  include_context 'API v3 Admin'

  let!(:admin_user) do
    Spree.admin_user_class.create!(
      password: 'secret123',
      first_name: 'Ada',
      last_name: 'Admin',
      email: 'admin@example.com'
    ).tap { |admin| Spree::RoleUser.create!(user: admin, role: Spree::Role.default_admin_role) }
  end

  describe 'POST #create' do
    before do
      allow(Spree::Events).to receive(:enabled?).and_return(true)
    end
    it 'publishes the password reset event and returns 202' do
      allow(Spree::Events).to receive(:publish)

      post :create, params: { email: 'admin@example.com' }

      expect(response).to have_http_status(:accepted)
      expect(Spree::Events).to have_received(:publish).with(
        'admin_user.password_reset_requested',
        hash_including('reset_token' => an_instance_of(String), 'email' => 'admin@example.com', 'store_id' => store.prefixed_id),
        anything
      )
    end

    it 'returns 202 for unknown emails without publishing (no enumeration)' do
      allow(Spree::Events).to receive(:publish)

      post :create, params: { email: 'nobody@example.com' }

      expect(response).to have_http_status(:accepted)
      expect(Spree::Events).not_to have_received(:publish)
    end

    it 'ignores redirect_url when no allowed origins are configured' do
      allow(Spree::Events).to receive(:publish)

      post :create, params: { email: 'admin@example.com', redirect_url: 'https://evil.example.com' }

      expect(Spree::Events).to have_received(:publish) do |_name, payload, _meta|
        expect(payload).not_to have_key('redirect_url')
      end
    end

    # The link carries the reset token, so only the dashboard may receive it:
    # a storefront origin can be added by anyone who edits allowed origins.
    context 'with the dashboard hosted at a known origin' do
      before do
        allow(Spree::Stores::DashboardUrl).to receive(:call).and_return('https://admin.example.com')
        allow(Spree::Events).to receive(:publish)
      end

      it 'keeps a redirect_url on the dashboard origin' do
        post :create, params: { email: 'admin@example.com', redirect_url: 'https://admin.example.com/reset-password' }

        expect(Spree::Events).to have_received(:publish) do |_name, payload, _meta|
          expect(payload['redirect_url']).to eq('https://admin.example.com/reset-password')
        end
      end

      it 'ignores a redirect_url on an allowed storefront origin' do
        Spree::AllowedOrigin.create!(store: store, origin: 'https://attacker.example.com')

        post :create, params: { email: 'admin@example.com', redirect_url: 'https://attacker.example.com/reset' }

        expect(Spree::Events).to have_received(:publish) do |_name, payload, _meta|
          expect(payload).not_to have_key('redirect_url')
        end
      end

      it 'ignores a redirect_url for an account that is not staff of the store' do
        Spree.admin_user_class.create!(email: 'outsider@example.com', password: 'secret123')

        post :create, params: { email: 'outsider@example.com', redirect_url: 'https://admin.example.com/reset-password' }

        expect(Spree::Events).to have_received(:publish) do |_name, payload, _meta|
          expect(payload).not_to have_key('redirect_url')
        end
      end
    end
  end

  describe 'PATCH #update' do
    it 'sets the new password and returns a JWT with the admin user' do
      token = admin_user.generate_token_for(:password_reset)

      patch :update, params: { id: token, password: 'new-secret-123', password_confirmation: 'new-secret-123' }

      expect(response).to have_http_status(:ok)
      expect(json_response['token']).to be_present
      expect(json_response['user']['id']).to eq(admin_user.prefixed_id)
      expect(admin_user.reload.valid_password?('new-secret-123')).to be(true)
    end

    it 'refuses a page on an origin the store does not allow' do
      request.headers['Origin'] = 'https://attacker.example'
      request.headers['Sec-Fetch-Site'] = 'cross-site'
      token = admin_user.generate_token_for(:password_reset)

      patch :update, params: { id: token, password: 'new-secret-123', password_confirmation: 'new-secret-123' }

      expect(response).to have_http_status(:forbidden)
      expect(admin_user.reload.valid_password?('new-secret-123')).to be(false)
    end

    it 'accepts a browser without Fetch Metadata on an allowed origin' do
      Spree::AllowedOrigin.create!(store: store, origin: 'https://admin.example.com')
      request.headers['Origin'] = 'https://admin.example.com'
      token = admin_user.generate_token_for(:password_reset)

      patch :update, params: { id: token, password: 'new-secret-123', password_confirmation: 'new-secret-123' }

      expect(response).to have_http_status(:ok)
    end

    it 'revokes every pre-existing session, keeping only the fresh one' do
      stolen_token = Spree::RefreshToken.create_for(
        admin_user, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_ADMIN, request_env: {}
      )
      token = admin_user.generate_token_for(:password_reset)

      patch :update, params: { id: token, password: 'new-secret-123', password_confirmation: 'new-secret-123' }

      expect(response).to have_http_status(:ok)
      expect(Spree::RefreshToken.exists?(stolen_token.id)).to be(false)
      expect(Spree::RefreshToken.where(user: admin_user).count).to eq(1)
    end

    # The auto-sign-in is worthless if the token it mints cannot be redeemed —
    # the refresh endpoint only accepts its own audience.
    it 'mints the fresh session for the admin surface' do
      token = admin_user.generate_token_for(:password_reset)

      patch :update, params: { id: token, password: 'new-secret-123', password_confirmation: 'new-secret-123' }

      expect(response).to have_http_status(:ok)
      expect(Spree::RefreshToken.where(user: admin_user).last.audience).to eq('admin_api')
    end

    it 'rejects an invalid token' do
      patch :update, params: { id: 'bogus', password: 'new-secret-123', password_confirmation: 'new-secret-123' }

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'rejects a reset without a password, leaving the old one in place' do
      token = admin_user.generate_token_for(:password_reset)

      expect {
        patch :update, params: { id: token }
      }.not_to change { admin_user.reload.password_digest }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('validation_error')
    end

    it 'rejects a confirmation sent as an array, leaving the old password in place' do
      token = admin_user.generate_token_for(:password_reset)

      expect {
        patch :update, params: { id: token, password: 'new-secret-123', password_confirmation: ['different'] }
      }.not_to change { admin_user.reload.password_digest }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('validation_error')
    end

    # `password[k]=x` arrives as a Hash, not a password.
    it 'rejects a password sent as a hash' do
      token = admin_user.generate_token_for(:password_reset)

      expect {
        patch :update, params: { id: token, password: { a: 'x' }, password_confirmation: { a: 'x' } }
      }.not_to change { admin_user.reload.password_digest }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('validation_error')
    end
  end
end
