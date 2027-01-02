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
          include Spree::Api::V3::Store::CustomerRegistration

          allow_guest_storefront_access!

          # Accepting without being signed in registers a customer, so it has
          # the limits of registering (Store::CustomersController).
          rate_limit to: Spree::Api::Config[:rate_limit_register],
                     within: Spree::Api::Config[:rate_limit_window].seconds,
                     store: Rails.cache, only: :accept, by: :client_ip,
                     if: :registering?,
                     with: -> { render_rate_limited(limit: Spree::Api::Config[:rate_limit_register]) }
          rate_limit_per_server_key 'register', only: :accept, unless: :current_user

          # Both actions are token lookups, not prefixed-id reads — the
          # standing scope would 404 the unauthenticated invitee.
          skip_before_action :set_resource

          request_params 'AcceptCompanyInvitationParams', action: :accept do |body|
            body.attribute :password, :string, example: 'a-strong-password'
            body.attribute :password_confirmation, :string, example: 'a-strong-password'
            body.include_attributes Spree::Api::V3::Store::CustomerFieldsRequestSchema
            body.attribute :terms_of_service, :boolean,
                           permit: false,
                           description: "Whether the person ticked the storefront's terms of service box. Recorded as their consent."
          end

          # GET /api/v3/store/company_invitations/:token — what is being
          # joined.
          def show
            invitation = find_by_token!
            return render_no_longer_pending(invitation) unless invitation.pending?

            render json: serialize_resource(invitation)
          end

          # POST /api/v3/store/company_invitations/:token/accept
          #
          # Takes a registration payload (the account is created through the
          # customer-creation workflow, with the invited email), or an
          # authenticated request from a customer the invitation then binds
          # to. Returns the created membership, and with it a session for a
          # person who has just registered. Someone signed in keeps the
          # session they have, and the workflow refuses the token of a person
          # who already has an account, so it never signs anyone in to one.
          def accept
            invitation = find_by_token!
            return render_no_longer_pending(invitation) unless invitation.pending?

            result = Spree.company_invitation_accept_workflow.call(
              invitation: invitation,
              customer: current_user,
              customer_attributes: (registration_arguments(registration_params) if registering?)
            )

            if result.success?
              membership = result.value
              payload = Spree.api.company_membership_serializer.new(membership, params: serializer_params).to_h
              payload = payload.merge(new_customer_session(membership.customer)) if registering?

              render json: payload, status: :created
            elsif result.error.value == :invitation_not_pending
              # Accepted, withdrawn or run out since the check above.
              render_no_longer_pending(invitation)
            else
              render_result_error(result, code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:validation_error])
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

          def registering?
            current_user.nil?
          end

          # Token lookup, scoped to the current store.
          def find_by_token!
            Spree::CompanyInvitation.
              where(company_id: current_store.companies.select(:id)).
              find_by!(token: string_param(:token))
          end

          # Says why a real token no longer works, and nothing else about the
          # invitation: the code is all an acceptance page needs, and a link
          # can be old, forwarded or withdrawn on purpose. The status stays
          # 404, as it was when these tokens read as unknown ones.
          def render_no_longer_pending(invitation)
            code = ERROR_CODES.fetch(:"company_invitation_#{invitation.status}")

            render_error(code: code, message: I18n.t("spree.#{code}"), status: :not_found)
          end

          def registration_params
            params.permit(*declared_permitted_attributes)
          end
        end
      end
    end
  end
end
