require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Sellers::Invitations::AcceptanceLinksController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin'

  let(:seller) { spree_sellers(:newcomer) }
  let(:invitation) do
    Spree::Invitation.create!(
      email: 'invitee1@example.com',
      resource: seller,
      role: seller.default_user_role,
      inviter: admin_user
    )
  end

  before { request.headers.merge!(headers) }

  describe 'GET #show' do
    context 'with a key that can change sellers' do
      let(:caller_key) do
        Spree::ApiKey.create!(
          name: 'API key 1',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: ['write_sellers']
        )
      end
      let(:headers) { { 'x-spree-api-key' => caller_key.plaintext_token } }

      it 'returns the link with its token' do
        get :show, params: { seller_id: seller.prefixed_id, invitation_id: invitation.prefixed_id }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['acceptance_url']).to include(invitation.token)
      end
    end

    context 'with a key that can only read sellers' do
      let(:caller_key) do
        Spree::ApiKey.create!(
          name: 'API key 2',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: ['read_sellers']
        )
      end
      let(:headers) { { 'x-spree-api-key' => caller_key.plaintext_token } }

      it 'is forbidden' do
        get :show, params: { seller_id: seller.prefixed_id, invitation_id: invitation.prefixed_id }, as: :json

        expect(response).to have_http_status(:forbidden)
        expect(response.body).not_to include(invitation.token)
      end
    end
  end
end
