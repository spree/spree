# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Admin Staff API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  use_record_fixtures

  include_context 'API v3 Admin'

  let(:Authorization) { "Bearer #{admin_jwt_token}" }
  let(:admin_role) { Spree::Role.default_admin_role }

  # The shared `admin_user` already holds a role, but its resource defaults to `Spree::Current.store`, which may
  # not be set during request specs. We explicitly create the staff member
  # and pin the role assignment to `store` so the staff list returns it.
  let!(:staff_member) do
    user = admin_user
    user.role_users.find_or_create_by!(role: admin_role)
    user
  end

  path '/api/v3/admin/admin_users' do
    get 'List staff' do
      tags 'Staff'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Returns admin users with at least one role assignment on the current store.'
      admin_scope :read, :staff

      admin_sdk_example 'admin-users/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      filter_parameters_for

      response '200', 'staff found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data']).to be_an(Array)
          expect(data['data'].pluck('id')).to include(staff_member.prefixed_id)
        end
      end
    end
  end

  path '/api/v3/admin/admin_users/{id}' do
    let(:id) { staff_member.prefixed_id }

    get 'Show a staff member' do
      tags 'Staff'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      admin_scope :read, :staff

      admin_sdk_example 'admin-users/get'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated fields to expand: inviter, sessions.'

      response '200', 'staff member found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to eq(staff_member.prefixed_id)
          expect(data['status']).to eq('active')
          expect(data['roles']).to be_an(Array)
          expect(data['roles'].pluck('name')).to include('admin')
          expect(data).not_to have_key('sessions')
        end
      end

      response '200', 'staff member found with sessions and inviter' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:expand) { 'inviter,sessions' }
        let(:inviter) do
          Spree.admin_user_class.create!(
            email: "admin#{SecureRandom.hex(3)}@example.com",
            password: 'secret123',
            first_name: 'Ada',
            last_name: 'Inviter'
          ).tap { |admin| Spree::RoleUser.create!(user: admin, role: Spree::Role.default_admin_role) }
        end

        before do
          Spree::Invitation.create!(
            role: Spree::Role.create!(name: "Role #{SecureRandom.hex(3)}", resource: @default_store),
            email: "invitee#{SecureRandom.hex(3)}@example.com",
            resource: store,
            inviter: inviter
          ).
            update_columns(invitee_type: staff_member.class.polymorphic_name, invitee_id: staff_member.id, status: 'accepted')
          Spree::RefreshToken.create_for(staff_member, audience: 'admin_api',
                                                       request_env: { ip_address: '203.0.113.7', user_agent: 'Mozilla/5.0 Firefox/131.0' })
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['last_active_at']).to be_present
          expect(data['sessions'].sole).to include('ip_address' => '203.0.113.7', 'user_agent' => 'Mozilla/5.0 Firefox/131.0')
          expect(data['sessions'].sole).not_to have_key('token')
          expect(data['inviter']).to include('id' => inviter.prefixed_id, 'type' => 'admin_user', 'label' => 'Ada Inviter')
        end
      end
    end

    patch 'Update a staff member' do
      tags 'Staff'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Updates name fields and reassigns roles for the current store. ' \
                  '`role_ids` is a complete replacement — roles not in the array are removed for this store.'
      admin_scope :write, :staff

      admin_sdk_example 'admin-users/update'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true
      request_body_for

      response '200', 'staff member updated' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { { first_name: 'Renamed', role_ids: [admin_role.prefixed_id] } }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['first_name']).to eq('Renamed')
          expect(data['roles'].pluck('name')).to include('admin')
        end
      end
    end

    delete 'Remove a staff member from this store' do
      tags 'Staff'
      security [api_key: [], bearer_auth: []]
      description "Removes the user's role assignments on the current store. The account is preserved — the user keeps access to any other stores. " \
                  'Removing a role needs the same rights as granting it, and the store always keeps at least one admin.'
      admin_scope :write, :staff

      admin_sdk_example 'admin-users/delete'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true

      response '204', 'staff removed from store' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        # The store must keep an admin, so another one stays behind.
        before { spree_admin_users(:admin).role_users.find_or_create_by!(role: admin_role) }

        run_test! do |response|
          # Account still exists; only the per-store RoleUser is gone.
          expect(Spree.admin_user_class.exists?(staff_member.id)).to be true
          expect(staff_member.role_users.where(role: store.roles).exists?).to be false
        end
      end
    end
  end
end
