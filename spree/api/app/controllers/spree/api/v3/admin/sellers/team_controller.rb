module Spree
  module Api
    module V3
      module Admin
        module Sellers
          # The people who run one of the marketplace's sellers.
          #
          # The operator's view of what the seller panel manages for itself. It
          # exists because the operator is the only one who can repair a seller
          # nobody can sign in to any more — the last member left, or the wrong
          # person was invited — which a seller by definition cannot do from
          # inside their own panel.
          #
          # Inviting someone is the invitations endpoint next to this one.
          class TeamController < Admin::BaseController
            scoped_resource :sellers

            before_action :set_seller
            before_action :set_member, only: [:update, :destroy]

            request_params 'SellerTeamMemberUpdateParams', action: :update do |body|
              body.attribute :role_ids, :array, of: :string, required: true,
                                                example: ['role_UkLWZg9DAJ'],
                                                description: "The member's roles on this seller, replacing the ones they hold. " \
                                                             'Ids from `GET /admin/sellers/:seller_id/roles`.'
            end

            # Listed once each, however many roles they hold.
            def index
              members = @seller.users.distinct.with_attached_avatar.includes(spree_roles: :seller_role)
              render json: { data: members.map { |member| serialize_member(member) } }
            end

            # Changes a member's roles, so staff can repair a team without
            # removing and inviting people again. Ids resolve through this
            # seller's own roles: any other answers 404, including a store
            # role's, which would otherwise make the member a store admin.
            def update
              role_ids = Array(params[:role_ids]).compact_blank
              if role_ids.empty?
                return render_error(
                  code: ERROR_CODES[:validation_error],
                  message: I18n.t('spree.seller_team_member_role_required'),
                  status: :unprocessable_content
                )
              end

              roles = role_ids.map { |role_id| @seller.roles.find_by_prefix_id!(role_id) }
              unless @seller.replace_member_roles(@member, roles)
                return render_error(
                  code: ERROR_CODES[:validation_error],
                  message: @seller.errors.full_messages.to_sentence,
                  status: :unprocessable_content
                )
              end

              render json: serialize_member(@member.reload)
            end

            # Revokes a member's access. Unlike the seller's own panel this
            # does not insist on leaving one member behind: emptying the team
            # is a state only the operator can undo, and refusing it here
            # would leave them unable to remove somebody who should not have
            # access — the reason this endpoint exists.
            def destroy
              # Under the lock a role change takes, so a change cannot keep a
              # second owner it saw while that owner is removed.
              @seller.with_lock { @seller.remove_user(@member) }
              head :no_content
            end

            protected

            def read_actions
              %w[index]
            end

            private

            def set_seller
              @seller = current_store.sellers.find_by_prefix_id!(params[:seller_id])
              authorize! :show, @seller
              authorize! :update, @seller if action_name == 'update'
            end

            def set_member
              @member = @seller.users.distinct.find_by_prefix_id!(params[:id])
            end

            def serialize_member(member)
              Spree.api.admin_seller_team_member_serializer.new(
                member, params: { store: current_store, seller: @seller }
              ).to_h
            end
          end
        end
      end
    end
  end
end
