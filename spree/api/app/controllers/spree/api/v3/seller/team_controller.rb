module Spree
  module Api
    module V3
      module Seller
        # The people who run this seller.
        #
        # Rooted at `current_seller` throughout, so a seller can only ever see
        # and change their own team. Inviting reuses the workflow the operator
        # calls, which means one invitation rail and one set of hooks.
        #
        # Nobody hands out more than they hold, and only an owner invites an
        # owner or removes one (see Seller::RoleGrantGuard). Every invitation
        # carries the seller's owner role, so only owners invite.
        class TeamController < Seller::BaseController
          include Spree::Api::V3::Seller::RoleGrantGuard

          scoped_resource :seller_team

          before_action :set_member, only: [:destroy]

          request_params :team_member do |body|
            body.attribute :email, :string, required: true, example: 'colleague@acme.test'
          end

          def index
            render json: { data: members.map { |member| serialize_member(member) } }
          end

          # Invites a colleague onto this seller's team. They join when they
          # accept, on the same invitation rail — and same email — the
          # marketplace operator's invitations use.
          #
          # Not `Spree::Sellers::Invite`: that workflow means "open this seller
          # for its first owner" and moves the seller to `invited`. A trading
          # seller's status must not flip because someone hired staff, and the
          # workflow rightly refuses an approved seller. Hiring is not a
          # lifecycle transition.
          def create
            role = current_seller.default_user_role

            with_team_lock do
              next if reject_unauthorized_role_grant!([role.id])

              invitation = current_seller.invitations.new(email: params[:email], role: role, inviter: try_spree_current_user)

              if invitation.save
                render json: serialize_invitation(invitation), status: :created
              else
                render_validation_error(invitation.errors)
              end
            end
          end

          # Revokes a member's access. The seller keeps at least one member:
          # emptying the team would leave a seller nobody can sign in to, and
          # only the operator could put someone back.
          #
          # Counted, checked and removed under a lock on the seller. Unlocked,
          # two concurrent deletes against a two-member team both see two and
          # both proceed — the one state this endpoint exists to prevent, and
          # one a seller cannot repair themselves.
          def destroy
            with_team_lock do
              # `distinct`: `users` reaches through role_users, so a member
              # holding two roles on this seller is counted twice — while
              # `remove_user` deletes every one of their roles at once. Without
              # it, a two-role seller with one person reads as a team of two
              # and this check would let them remove themselves.
              if current_seller.users.distinct.count <= 1
                next render_error(
                  code: ErrorHandler::ERROR_CODES[:processing_error],
                  message: I18n.t('spree.seller_team_last_member'),
                  status: :unprocessable_content
                )
              end
              # Removing a member also withdraws their pending invitations, so
              # those roles are judged too. Invitations are read first: one
              # accepted in between then still shows up, as a role.
              invited = current_seller.pending_invitations_for(@member).includes(:role).map(&:role)
              roles = invited + @member.spree_roles.for_resource(current_seller).to_a
              next if reject_unauthorized_role_removal!(@member, roles.compact.uniq)

              current_seller.remove_user(@member)
              head :no_content
            end
          end

          protected

          def read_actions
            %w[index]
          end

          private

          def members
            # `distinct`: a member holding two roles here is one person.
            @members ||= current_seller.users.distinct.with_attached_avatar.to_a
          end

          def set_member
            @member = current_seller.users.find_by_prefix_id!(params[:id])
          end

          def serialize_member(member)
            Spree.api.seller_team_member_serializer.new(member, params: { store: current_store, owner_ids: owner_ids }).to_h
          end

          def owner_ids
            @owner_ids ||= Spree::RoleUser.where(role: current_seller.roles.select(&:owner?)).pluck(:user_id).to_set
          end

          def serialize_invitation(invitation)
            Spree.api.seller_invitation_serializer.new(invitation, params: { store: current_store }).to_h
          end
        end
      end
    end
  end
end
