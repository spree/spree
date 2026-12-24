require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::CompanyInvitationsController, type: :controller do
  render_views

  include_context 'API v3 Store'

  let(:company) { Spree::Company.create!(store: store, name: 'Acme Industrial') }
  let!(:invitation) { Spree::CompanyInvitation.create!(company: company, email: 'new@example.com') }

  describe 'GET #show (token lookup, unauthenticated)' do
    before { request.headers.merge!(api_key_headers) }

    it 'shows what is being joined' do
      get :show, params: { token: invitation.token }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['email']).to eq('new@example.com')
      expect(json_response['company_name']).to eq('Acme Industrial')
      expect(json_response['store_name']).to eq(store.name)
      expect(json_response).not_to have_key('token')
    end

    it 'leaves the company out unless it is expanded' do
      get :show, params: { token: invitation.token }, as: :json
      expect(json_response).not_to have_key('company')

      get :show, params: { token: invitation.token, expand: 'company' }, as: :json
      expect(json_response['company']).to include('id' => company.prefixed_id, 'name' => 'Acme Industrial')
    end

    it '404s an expired token' do
      invitation.update!(expires_at: 1.day.ago)

      get :show, params: { token: invitation.token }, as: :json

      expect(response).to have_http_status(:not_found)
    end

    it '404s a revoked token' do
      invitation.revoke!

      get :show, params: { token: invitation.token }, as: :json

      expect(response).to have_http_status(:not_found)
    end

    it '404s garbage' do
      get :show, params: { token: 'nope' }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'POST #accept' do
    context 'with a registration payload' do
      before { request.headers.merge!(api_key_headers) }

      it 'registers the invited email and lands as a membership' do
        post :accept, params: {
          token: invitation.token,
          first_name: 'Ada', password: 'Sup3r-secret', password_confirmation: 'Sup3r-secret'
        }, as: :json

        expect(response).to have_http_status(:created)
        expect(json_response['id']).to start_with('cmem_')
        expect(json_response['email']).to eq('new@example.com')
        expect(invitation.reload).to be_accepted
      end

      it 'tells someone who already has an account to sign in' do
        Spree.customer_class.create!(password: 'secret123', first_name: 'Jane', last_name: 'Doe', email: invitation.email)

        post :accept, params: {
          token: invitation.token, password: 'Sup3r-secret', password_confirmation: 'Sup3r-secret'
        }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('validation_error')
        expect(json_response['error']['details']['email'].sole).to include('Sign in')
      end

      it 'fails a bad registration and keeps the invitation pending' do
        post :accept, params: { token: invitation.token, password: 'x' }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(invitation.reload).to be_pending
      end
    end

    context 'authenticated' do
      before { request.headers.merge!(bearer_headers) }

      it 'binds the invitation to the customer it was addressed to' do
        invitation.update!(email: user.email)

        post :accept, params: { token: invitation.token }, as: :json

        expect(response).to have_http_status(:created)
        expect(invitation.reload.customer).to eq(user)
        expect(company.memberships.sole.customer).to eq(user)
      end

      # The token names one person: spending it from an unrelated signed-in
      # account would hand that account standing over the company.
      it 'refuses when the signed-in customer owns a different email' do
        post :accept, params: { token: invitation.token }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(invitation.reload).to be_pending
        expect(company.memberships.reload).to be_empty
      end
    end

    it '422s a spent token' do
      request.headers.merge!(api_key_headers)
      invitation.update!(accepted_at: Time.current)

      post :accept, params: { token: invitation.token }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

end
