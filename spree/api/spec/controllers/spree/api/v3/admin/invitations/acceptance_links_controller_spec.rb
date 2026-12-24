require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Invitations::AcceptanceLinksController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin'

  let!(:admin_role) { Spree::Role.default_admin_role }
  let(:staff_role) { Spree::Role.create!(name: 'staff', permissions: %w[read_orders], resource: store) }
  let(:invitation) do
    Spree::Invitation.create!(
      email: 'invitee1@example.com',
      inviter: spree_admin_users(:admin),
      resource: store,
      role: staff_role
    )
  end

  before { request.headers.merge!(headers) }

  describe 'GET #show' do
    context 'as a super-admin' do
      let(:headers) { bearer_headers }

      it 'returns the link with its token' do
        get :show, params: { invitation_id: invitation.prefixed_id }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['acceptance_url']).to include(invitation.token)
      end

      it 'does not find an invitation of another store' do
        other = Spree::Invitation.create!(
          role: spree_stores(:other).default_user_role,
          email: 'invitee2@example.com',
          inviter: spree_admin_users(:admin),
          resource: spree_stores(:other)
        )

        get :show, params: { invitation_id: other.prefixed_id }, as: :json

        expect(response).to have_http_status(:not_found)
      end
    end

    # Reading staff is not enough: the token creates the account and grants
    # the role, so it is authorized like sending the invitation.
    context 'with a secret key that can only read staff' do
      let(:caller_key) do
        Spree::ApiKey.create!(
          name: 'API key 1',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: ['read_staff']
        )
      end
      let(:headers) { { 'x-spree-api-key' => caller_key.plaintext_token } }

      it 'is forbidden' do
        get :show, params: { invitation_id: invitation.prefixed_id }, as: :json

        expect(response).to have_http_status(:forbidden)
        expect(response.body).not_to include(invitation.token)
      end
    end

    context 'as a non-admin staff member who can write staff' do
      let(:inviter_role) { Spree::Role.create!(name: 'team_manager', permissions: %w[write_staff read_orders], resource: store) }
      let(:staff_admin) do
        Spree.admin_user_class.create!(email: 'staffer@example.com', password: 'secret123').tap { |user| Spree::RoleUser.create!(user: user, role: inviter_role) }
      end
      let(:headers) do
        { 'Authorization' => "Bearer #{Spree::Api::V3::TestingSupport.generate_jwt(staff_admin, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_ADMIN)}" }
      end

      it 'returns the link for a role it may grant' do
        get :show, params: { invitation_id: invitation.prefixed_id }, as: :json

        expect(response).to have_http_status(:ok)
      end

      it 'is forbidden for an invitation into the admin role' do
        admin_invitation = Spree::Invitation.create!(
          email: 'invitee3@example.com',
          inviter: spree_admin_users(:admin),
          resource: store,
          role: admin_role
        )

        get :show, params: { invitation_id: admin_invitation.prefixed_id }, as: :json

        expect(response).to have_http_status(:forbidden)
        expect(response.body).not_to include(admin_invitation.token)
      end
    end
  end
end
