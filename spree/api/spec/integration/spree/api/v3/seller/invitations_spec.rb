# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Seller Invitations API', type: :request, swagger_doc: 'api-reference/seller.yaml' do
  use_record_fixtures

  include_context 'API v3 Seller'

  # The seeded role rather than the shared context's products-only one — this
  # is what a member of a seller's team actually holds on their own seller.
  let(:seller_role) { seller.default_user_role }

  let(:pending_invitation) do
    Spree::Invitation.create!(
      role: seller.default_user_role,
      resource: seller,
      inviter: seller_user,
      email: 'colleague@acme.test'
    )
  end

  path '/api/v3/seller/invitations' do
    get 'List pending invitations' do
      tags 'Team'
      produces 'application/json'
      security [bearer_auth: []]
      description <<~DESC
        Offers nobody has accepted yet, newest first.

        Pending only — an accepted invitation is a team member, and shows up on
        `GET /api/v3/seller/team` instead.

        Sending an invitation lives on `team`, because that is hiring. Chasing or
        withdrawing one is bookkeeping on the offer itself, so it lives here.
      DESC

      seller_sdk_example 'invitations/list'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true

      response '200', 'invitations listed' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }

        before { pending_invitation }

        schema type: :object,
               properties: {
                 data: { type: :array, items: { '$ref' => '#/components/schemas/Invitation' } }
               },
               required: %w[data]

        run_test! do |response|
          data = JSON.parse(response.body)['data']
          expect(data.map { |invitation| invitation['id'] }).to include(pending_invitation.prefixed_id)
        end
      end
    end
  end

  path '/api/v3/seller/invitations/{invitation_id}/acceptance_link' do
    parameter name: :invitation_id, in: :path, type: :string, description: 'Invitation ID'

    get 'Get an invitation acceptance link' do
      tags 'Team'
      produces 'application/json'
      security [bearer_auth: []]
      description <<~DESC
        The link a colleague opens to join the team. It carries the invitation's
        token, so the listing never includes it; fetch it when someone asks to
        copy the link.

        Reading it is granting the invitation's role, so it is refused with
        `403` unless the caller may grant that role: only an owner for the
        owner role, and only a role holding nothing beyond the caller's own
        permissions. Needs `write_seller_team`.
      DESC

      seller_sdk_example 'invitations/acceptance-link'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true

      response '200', 'acceptance link found' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:invitation_id) { pending_invitation.prefixed_id }

        schema '$ref' => '#/components/schemas/InvitationAcceptanceLink'

        run_test! do |response|
          expect(JSON.parse(response.body)['acceptance_url']).to include(pending_invitation.token)
        end
      end

      response '403', "the caller may not grant the invitation's role" do
        let(:manager_role) { Spree::Role.create!(name: 'Manager', resource: seller, permissions: %w[write_seller_team]) }
        let(:manager) do
          Spree.admin_user_class.create!(email: 'manager@acme.test', password: 'secret123').tap { |user| seller.add_user(user, manager_role) }
        end
        let(:Authorization) do
          "Bearer #{Spree::Api::V3::TestingSupport.generate_jwt(manager, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_SELLER)}"
        end
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:invitation_id) { pending_invitation.prefixed_id }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test! do |response|
          expect(response.body).not_to include(pending_invitation.token)
        end
      end
    end
  end

  path '/api/v3/seller/invitations/{id}/resend' do
    parameter name: :id, in: :path, type: :string, description: 'Invitation ID'

    patch 'Resend an invitation' do
      tags 'Team'
      produces 'application/json'
      security [bearer_auth: []]
      description <<~DESC
        Sends the invitation email again, for a colleague who never got the first
        one. The invitation's `expires_at` moves to 14 days after the resend,
        but never past 30 days after the invitation was created. An
        invitation whose window has closed, or that was already accepted, is
        refused with 422 rather than re-sent; a revoked invitation is not
        found (404). Resending is bounded like inviting: `403` unless the
        caller may grant the invitation's role.
      DESC

      seller_sdk_example 'invitations/resend'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true

      response '200', 'invitation resent' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:id) { pending_invitation.prefixed_id }

        schema '$ref' => '#/components/schemas/Invitation'

        run_test!
      end

      response '422', 'the invitation has expired or was already accepted' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:id) { pending_invitation.prefixed_id }

        before { pending_invitation.update_column(:expires_at, 1.day.ago) }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end

      response '404', "another seller's invitation, or a revoked one" do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:other_seller) { spree_sellers(:northwind) }
        let(:id) do
          Spree::Invitation.create!(
            role: other_seller.default_user_role,
            resource: other_seller,
            inviter: seller_user,
            email: 'elsewhere@acme.test'
          ).prefixed_id
        end

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/seller/invitations/{id}' do
    parameter name: :id, in: :path, type: :string, description: 'Invitation ID'

    delete 'Revoke an invitation' do
      tags 'Team'
      produces 'application/json'
      security [bearer_auth: []]
      description <<~DESC
        Withdraws an offer that has not been accepted. An owner may withdraw any
        invitation. Anyone else may withdraw only one whose role is not the owner
        role and holds nothing beyond their own permissions; otherwise `403`.
      DESC

      seller_sdk_example 'invitations/delete'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true

      response '204', 'invitation revoked' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:id) { pending_invitation.prefixed_id }

        run_test!
      end

      response '404', "another seller's invitation" do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:other_seller) { spree_sellers(:northwind) }
        let(:id) do
          Spree::Invitation.create!(
            role: other_seller.default_user_role,
            resource: other_seller,
            inviter: seller_user,
            email: 'elsewhere@acme.test'
          ).prefixed_id
        end

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end
end
