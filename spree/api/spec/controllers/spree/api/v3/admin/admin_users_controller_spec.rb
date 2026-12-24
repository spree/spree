require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::AdminUsersController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin'

  let!(:admin_role) { Spree::Role.default_admin_role }
  let(:staff_role) { Spree::Role.create!(resource: @default_store, name: 'staff') }
  # A staff member already on this store (so the controller's store-scoped
  # `scope` resolves them) but without the admin role.
  let!(:target) do
    Spree.admin_user_class.create!(email: 'target@example.com', password: 'secret123').tap do |u|
      Spree::RoleUser.create!(user: u, role: staff_role)
    end
  end

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    let(:headers) { bearer_headers }

    before { Spree::RefreshToken.create!(user: target, audience: 'admin_api', expires_at: Spree::RefreshToken.default_expiry.from_now, ip_address: '203.0.113.7') }

    it 'sends when each member was last active' do
      get :index, as: :json

      row = response.parsed_body['data'].find { |user| user['id'] == target.prefixed_id }
      expect(row['last_active_at']).to be_present
    end

    it 'never lists sessions, which carry IP addresses, nor inviters' do
      get :index, params: { expand: 'sessions,sessions.user,inviter' }, as: :json

      expect(response.body).not_to include('203.0.113.7')
      expect(response.parsed_body['data']).to all(satisfy { |row| !row.key?('sessions') && !row.key?('inviter') })
    end
  end

  describe 'PATCH #update — role-grant privilege escalation' do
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

      it 'forbids granting the admin role' do
        patch :update, params: { id: target.prefixed_id, role_ids: [admin_role.prefixed_id] }, as: :json

        expect(response).to have_http_status(:forbidden)
        expect(target.reload.spree_admin?(store)).to be(false)
      end

      it 'still allows assigning a non-admin role' do
        other_role = Spree::Role.create!(resource: @default_store, name: 'support')

        patch :update, params: { id: target.prefixed_id, role_ids: [other_role.prefixed_id] }, as: :json

        expect(response).to have_http_status(:ok)
        expect(target.role_users.where(role: other_role)).to exist
      end
    end

    context 'authenticated as a staff JWT without staff permissions' do
      let(:orders_role) { Spree::Role.create!(resource: @default_store, name: 'orders_only', permissions: %w[write_orders]) }
      let(:staff_admin) do
        Spree.admin_user_class.create!(email: 'staffer@example.com', password: 'secret123').tap { |u| Spree::RoleUser.create!(user: u, role: orders_role) }
      end
      let(:headers) do
        api_key_headers.merge('Authorization' => "Bearer #{Spree::Api::V3::TestingSupport.generate_jwt(staff_admin, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_ADMIN)}")
      end

      # Staff records are invisible to a caller without staff permissions —
      # the ability-scoped lookup 404s before any role mutation is reachable.
      it 'cannot promote an account to admin' do
        patch :update, params: { id: target.prefixed_id, role_ids: [admin_role.prefixed_id] }, as: :json

        expect(response).to have_http_status(:not_found)
        expect(target.reload.spree_admin?(store)).to be(false)
      end

      it 'cannot assign any role' do
        expect {
          patch :update, params: { id: target.prefixed_id, role_ids: [staff_role.prefixed_id] }, as: :json
        }.not_to change { target.role_users.where(role: store.roles).count }

        expect(response).to have_http_status(:not_found)
      end

      # Unknown role ids must not slip the gates: the reconciliation would
      # otherwise strip the target's existing roles.
      it 'cannot mutate roles with unresolved role ids' do
        expect {
          patch :update, params: { id: target.prefixed_id, role_ids: ['role_nonexistent'] }, as: :json
        }.not_to change { target.role_users.where(role: store.roles).count }

        expect(response).to have_http_status(:not_found)
      end
    end

    context 'authenticated as a staff JWT holding write_staff' do
      let(:manager_role) { Spree::Role.create!(resource: @default_store, name: 'team_manager', permissions: %w[write_staff]) }
      let(:staff_admin) do
        Spree.admin_user_class.create!(email: 'staffer@example.com', password: 'secret123').tap { |u| Spree::RoleUser.create!(user: u, role: manager_role) }
      end
      let(:headers) do
        api_key_headers.merge('Authorization' => "Bearer #{Spree::Api::V3::TestingSupport.generate_jwt(staff_admin, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_ADMIN)}")
      end

      it 'allows assigning a non-privileged role' do
        patch :update, params: { id: target.prefixed_id, role_ids: [staff_role.prefixed_id] }, as: :json

        expect(response).to have_http_status(:ok)
        expect(target.role_users.where(role: staff_role)).to exist
      end

      it 'forbids promoting an account to admin' do
        patch :update, params: { id: target.prefixed_id, role_ids: [admin_role.prefixed_id] }, as: :json

        expect(response).to have_http_status(:forbidden)
        expect(target.reload.spree_admin?(store)).to be(false)
      end

      # Removal is bounded like granting: a staff manager cannot strip the
      # owners' admin role and lock them out.
      it 'forbids removing a store owner' do
        owner = spree_admin_users(:admin)

        delete :destroy, params: { id: owner.prefixed_id }, as: :json

        expect(response).to have_http_status(:forbidden)
        expect(owner.reload.spree_admin?(store)).to be(true)
      end

      it 'forbids clearing an owner\'s roles' do
        owner = spree_admin_users(:admin)

        patch :update, params: { id: owner.prefixed_id, role_ids: [] }, as: :json

        expect(response).to have_http_status(:forbidden)
        expect(owner.reload.spree_admin?(store)).to be(true)
      end

      it 'still removes a member it could have added' do
        delete :destroy, params: { id: target.prefixed_id }, as: :json

        expect(response).to have_http_status(:no_content)
        expect(target.role_users.where(role: store.roles)).not_to exist
      end

      it 'revokes the member\'s other pending invitations, so they cannot rejoin' do
        target.role_users.destroy_all
        invitation = Spree::Invitation.create!(
          inviter: spree_admin_users(:admin),
          resource: store,
          role: staff_role,
          email: target.email
        )
        Spree::RoleUser.create!(user: target, role: staff_role)

        delete :destroy, params: { id: target.prefixed_id }, as: :json

        expect(response).to have_http_status(:no_content)
        expect(Spree::Invitation.find_by(id: invitation.id)).to be_nil
      end

      it 'revokes the member\'s pending invitations when their roles are cleared' do
        target.role_users.destroy_all
        invitation = Spree::Invitation.create!(
          inviter: spree_admin_users(:admin),
          resource: store,
          role: staff_role,
          email: target.email
        )
        Spree::RoleUser.create!(user: target, role: staff_role)

        patch :update, params: { id: target.prefixed_id, role_ids: [] }, as: :json

        expect(response).to have_http_status(:ok)
        expect(target.role_users.where(role: store.roles)).not_to exist
        expect(Spree::Invitation.find_by(id: invitation.id)).to be_nil
      end

      it 'revokes the member\'s pending invitations when the roles named are none of this store\'s' do
        target.role_users.destroy_all
        invitation = Spree::Invitation.create!(
          inviter: spree_admin_users(:admin),
          resource: store,
          role: staff_role,
          email: target.email
        )
        Spree::RoleUser.create!(user: target, role: staff_role)
        other_store_role = Spree::Role.create!(name: 'Role 5', resource: spree_stores(:other))

        patch :update, params: { id: target.prefixed_id, role_ids: [other_store_role.prefixed_id] }, as: :json

        expect(response).to have_http_status(:ok)
        expect(target.role_users.where(role: store.roles)).not_to exist
        expect(Spree::Invitation.find_by(id: invitation.id)).to be_nil
      end

      it 'forbids assigning a role whose permissions exceed its own' do
        owner_role = Spree::Role.create!(
          resource: @default_store,
          name: 'owner',
          permissions: Spree.permissions.grantable_keys(:store)
        )

        patch :update, params: { id: target.prefixed_id, role_ids: [owner_role.prefixed_id] }, as: :json

        expect(response).to have_http_status(:forbidden)
        expect(target.role_users.where(role: owner_role)).not_to exist
      end
    end

    context 'authenticated as a super-admin JWT' do
      let(:headers) { bearer_headers }

      it 'allows granting the admin role' do
        patch :update, params: { id: target.prefixed_id, role_ids: [admin_role.prefixed_id] }, as: :json

        expect(response).to have_http_status(:ok)
        expect(target.reload.spree_admin?(store)).to be(true)
      end

      it 'refuses removing the last admin' do
        Spree::RoleUser.where(role: admin_role).where.not(user: admin_user).destroy_all

        delete :destroy, params: { id: admin_user.prefixed_id }, as: :json

        expect(response).to have_http_status(:forbidden)
        expect(admin_user.reload.spree_admin?(store)).to be(true)
      end

      it 'removes an admin while another remains' do
        other_admin = spree_admin_users(:admin)

        delete :destroy, params: { id: other_admin.prefixed_id }, as: :json

        expect(response).to have_http_status(:no_content)
        expect(other_admin.reload.spree_admin?(store)).to be(false)
      end
    end
  end
end
