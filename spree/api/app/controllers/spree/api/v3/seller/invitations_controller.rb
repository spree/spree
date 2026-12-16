module Spree
  module Api
    module V3
      module Seller
        # Invitations this seller has sent that nobody has accepted yet.
        #
        # Separate from `TeamController` because they are different things: a
        # member is a person who can sign in, an invitation is an offer that
        # may lapse. Creating one still belongs to the team endpoint — hiring
        # is what the seller is doing — while chasing or withdrawing one is
        # bookkeeping on the offer itself.
        #
        # Rooted at `current_seller.invitations` throughout, so a seller can
        # neither see nor touch an invitation sent by anyone else. Resending
        # is bounded like inviting, and withdrawing like removing a member
        # (see Seller::RoleGrantGuard).
        class InvitationsController < Seller::BaseController
          include Spree::Api::V3::InvitationResend
          include Spree::Api::V3::Seller::RoleGrantGuard

          scoped_resource :seller_team

          before_action :set_invitation, only: [:destroy]
          before_action :set_resend_invitation, only: [:resend]

          # Pending only: an accepted invitation is a team member, and the
          # panel already lists those.
          def index
            invitations = current_seller.invitations.pending.includes(:role, :inviter).order(created_at: :desc)

            render json: { data: invitations.map { |invitation| serialize(invitation) } }
          end

          # Withdraws an offer that has not been accepted.
          def destroy
            with_team_lock do
              next if reject_unauthorized_role_removal!(nil, [@invitation.role])

              @invitation.destroy
              head :no_content
            end
          end

          # Sends the invitation email again, for a colleague who never got
          # the first one. The model refuses once the invitation has expired
          # or been accepted, and says so rather than silently doing nothing.
          def resend
            with_team_lock do
              next if reject_unauthorized_role_grant!([@invitation.role_id])

              render_invitation_resend(@invitation) { |invitation| serialize(invitation) }
            end
          end

          protected

          def read_actions
            %w[index]
          end

          private

          def set_invitation
            @invitation = current_seller.invitations.pending.find_by_prefix_id!(params[:id])
          end

          # Any status, so an accepted invitation is refused with the reason
          # rather than reported as missing.
          def set_resend_invitation
            @invitation = current_seller.invitations.find_by_prefix_id!(params[:id])
          end

          def serialize(invitation)
            Spree.api.seller_invitation_serializer.new(
              invitation, params: { store: current_store }
            ).to_h
          end
        end
      end
    end
  end
end
