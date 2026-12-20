module Spree
  module Api
    module V3
      module Store
        # The invitee's side of an invitation: look up and accept by plaintext
        # token, unauthenticated. The token from the invite email IS the
        # credential, and the acceptance page must load before the invitee has
        # an account, even on a login-gated store — which is why this is the
        # one part of the company surface not reached through a node.
        #
        # Members revoke through the node
        # (Store::Companies::InvitationsController).
        class CompanyInvitationsController < ResourceController
          allow_guest_storefront_access!

          # Both actions are token lookups, not prefixed-id reads — the
          # standing scope would 404 the unauthenticated invitee.
          skip_before_action :set_resource

          request_params 'AcceptCompanyInvitationParams', action: :accept do |body|
            body.attribute :first_name, :string, example: 'Ada'
            body.attribute :last_name, :string, example: 'Lovelace'
            body.attribute :phone, :string
            body.attribute :password, :string, example: 'a-strong-password'
            body.attribute :password_confirmation, :string, example: 'a-strong-password'
          end

          # GET /api/v3/store/company_invitations/:token — what is being
          # joined. Expired and revoked tokens 404.
          def show
            invitation = find_by_token!

            render json: serialize_resource(invitation)
          end

          # POST /api/v3/store/company_invitations/:token/accept
          #
          # Takes a registration payload (the account is created through the
          # customer-creation workflow, with the invited email), or an
          # authenticated request from a customer the invitation then binds
          # to. Returns the created membership.
          def accept
            invitation = find_by_token!

            result = Spree.company_invitation_accept_workflow.call(
              invitation: invitation,
              customer: current_user,
              customer_attributes: current_user ? nil : registration_params.to_h
            )

            if result.success?
              render json: Spree.api.company_membership_serializer.new(
                result.value, params: serializer_params
              ).to_h, status: :created
            elsif result.value.respond_to?(:errors) && result.value.errors.any?
              render_validation_error(result.value.errors)
            else
              render_error(
                code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:validation_error],
                message: I18n.t('spree.company_invitations.not_pending'),
                status: :unprocessable_content
              )
            end
          end


          protected

          def model_class
            Spree::CompanyInvitation
          end

          def serializer_class
            Spree.api.company_invitation_serializer
          end

          # The lookup still names the company and the store, as it did
          # before `company` could be expanded.
          def serializer_params
            super.merge(invitee: true)
          end


          private

          # Token lookup, scoped to the current store and to pending rows —
          # a spent, revoked or expired token does not exist.
          def find_by_token!
            Spree::CompanyInvitation.pending.
              where(company_id: current_store.companies.select(:id)).
              find_by!(token: params[:token] || params[:id])
          end

          def registration_params
            params.permit(*declared_permitted_attributes)
          end
        end
      end
    end
  end
end
