require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::InvitationsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin'

  let!(:admin_role) { Spree::Role.default_admin_role }
  let(:staff_role) { Spree::Role.create!(resource: @default_store, name: 'staff') }

  before { request.headers.merge!(headers) }

  describe 'POST #create — role-grant privilege escalation' do
    # The admin-role grant is rejected before the inviter is even resolved, so
    # a secret API key (which has no human inviter) is the strictest principal
    # to assert the guard against.
    context 'authenticated via a secret API key (no human identity)' do
      let(:caller_key) do
        Spree::ApiKey.create!(
          name: 'API key 1',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: ['write_staff']
        )
      end
      let(:headers) { { 'x-spree-api-key' => caller_key.plaintext_token } }

      it 'forbids inviting straight into the admin role' do
        expect {
          post :create, params: { email: 'attacker@evil.com', role_id: admin_role.prefixed_id }, as: :json
        }.not_to change(Spree::Invitation, :count)

        expect(response).to have_http_status(:forbidden)
      end
    end

    context 'authenticated as a non-admin staff JWT' do
      let(:inviter_role) { Spree::Role.create!(resource: @default_store, name: 'team_manager', permissions: %w[write_staff]) }
      let(:staff_admin) do
        Spree.admin_user_class.create!(email: 'staffer@example.com', password: 'secret123').tap { |u| Spree::RoleUser.create!(user: u, role: inviter_role) }
      end
      let(:headers) do
        api_key_headers.merge('Authorization' => "Bearer #{Spree::Api::V3::TestingSupport.generate_jwt(staff_admin, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_ADMIN)}")
      end

      it 'forbids a non-admin from inviting into the admin role' do
        expect {
          post :create, params: { email: 'attacker@evil.com', role_id: admin_role.prefixed_id }, as: :json
        }.not_to change(Spree::Invitation, :count)

        expect(response).to have_http_status(:forbidden)
      end

      it 'allows inviting with a non-admin role' do
        expect {
          post :create, params: { email: 'new-staff@example.com', role_id: staff_role.prefixed_id }, as: :json
        }.to change(Spree::Invitation, :count).by(1)

        expect(response).to have_http_status(:created)
        expect(Spree::Invitation.last.role).to eq(staff_role)
      end

      # Leaving the role out used to fall back to the admin role.
      it 'refuses an invitation without a role' do
        expect {
          post :create, params: { email: 'attacker@evil.com' }, as: :json
        }.not_to change(Spree::Invitation, :count)

        expect(response).to have_http_status(:unprocessable_content)
      end

      it 'forbids inviting into a role whose permissions exceed its own' do
        owner_role = Spree::Role.create!(
          resource: @default_store,
          name: 'owner',
          permissions: Spree.permissions.grantable_keys(:store)
        )

        expect {
          post :create, params: { email: 'attacker@evil.com', role_id: owner_role.prefixed_id }, as: :json
        }.not_to change(Spree::Invitation, :count)

        expect(response).to have_http_status(:forbidden)
      end
    end

    context 'authenticated as a super-admin JWT' do
      let(:headers) { bearer_headers }

      it 'allows inviting with the admin role' do
        expect {
          post :create, params: { email: 'co-admin@example.com', role_id: admin_role.prefixed_id }, as: :json
        }.to change(Spree::Invitation, :count).by(1)

        expect(response).to have_http_status(:created)
        expect(Spree::Invitation.last.role).to eq(admin_role)
      end

      # A role names what it governs, so one owned elsewhere cannot be granted
      # on this store — the invitation is rejected as invalid rather than
      # unauthorized, since it is not a privilege question but a nonsensical one.
      it 'refuses inviting store staff into a role owned by another resource' do
        seller_role = Spree::Role.create!(
          name: 'seller_manager',
          resource: Spree::CustomerGroup.create!(name: 'Customer Group 1')
        )

        expect {
          post :create, params: { email: 'seller@example.com', role_id: seller_role.prefixed_id }, as: :json
        }.not_to change(Spree::Invitation, :count)

        expect(response).to have_http_status(:unprocessable_content)
      end
    end
  end

  describe 'GET #index' do
    let(:caller_key) do
      Spree::ApiKey.create!(
        name: 'API key 2',
        server_side: false,
        key_type: 'secret',
        store: store,
        scopes: ['read_staff']
      )
    end
    let(:headers) { { 'x-spree-api-key' => caller_key.plaintext_token } }
    let!(:invitation) do
      Spree::Invitation.create!(
        email: 'invitee1@example.com',
        inviter: spree_admin_users(:admin),
        resource: store,
        role: admin_role
      )
    end

    # The token creates the account and grants the role, so a read-only
    # principal must never see it.
    it 'does not expose the acceptance token' do
      get :index, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].first['id']).to eq(invitation.prefixed_id)
      expect(response.body).not_to include(invitation.token)
      expect(json_response['data'].first).not_to have_key('acceptance_url')
    end
  end

  describe 'PATCH #resend' do
    let(:headers) { bearer_headers }
    let!(:invitation) do
      Spree::Invitation.create!(
        inviter: spree_admin_users(:admin),
        resource: store,
        role: staff_role,
        email: 'late@example.com'
      )
    end

    it 'sends the invitation again and starts its 14 days over' do
      invitation.update_column(:expires_at, 1.hour.from_now)

      freeze_time do
        expect_any_instance_of(Spree::Invitation).to receive(:publish_event).with('invitation.resent')

        patch :resend, params: { id: invitation.prefixed_id }, as: :json

        expect(response).to have_http_status(:ok)
        expect(invitation.reload.expires_at).to eq(14.days.from_now)
        expect(json_response['expires_at']).to eq(invitation.expires_at.as_json)
      end
    end

    it 'refuses an expired invitation with a reason instead of answering success' do
      invitation.update_column(:expires_at, 1.hour.ago)
      expect_any_instance_of(Spree::Invitation).not_to receive(:publish_event)

      expect {
        patch :resend, params: { id: invitation.prefixed_id }, as: :json
      }.not_to change { invitation.reload.attributes }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['message']).to eq(I18n.t('spree.invitation_expired'))
    end

    it 'refuses an accepted invitation with a reason' do
      invitation.update_columns(status: 'accepted', accepted_at: Time.current)

      patch :resend, params: { id: invitation.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['message']).to eq(I18n.t('spree.invitation_already_accepted'))
    end

    it 'gives an invitation with no expiry a fresh window instead of failing' do
      invitation.update_column(:expires_at, nil)

      freeze_time do
        patch :resend, params: { id: invitation.prefixed_id }, as: :json

        expect(response).to have_http_status(:ok)
        expect(invitation.reload.expires_at).to eq(14.days.from_now)
      end
    end

    it "answers 422 with the record's errors when it fails validation" do
      invitation.update_column(:email, 'not-an-email')

      expect {
        patch :resend, params: { id: invitation.prefixed_id }, as: :json
      }.not_to change { invitation.reload.attributes }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('validation_error')
      expect(json_response['error']['details']).to have_key('email')
    end
  end
end
