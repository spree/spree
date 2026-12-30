module Spree
  module Api
    module V3
      module Admin
        # Public invitation acceptance — mounted under `/api/v3/admin/auth/...`
        # so the issued refresh-token cookie's path matches `/auth/refresh`.
        class InvitationAcceptancesController < BaseController
          include Spree::Api::V3::Admin::AuthCookies
          include Spree::Api::V3::TrustedOrigin

          verify_request_origin_on :accept

          skip_scope_check!
          skip_before_action :authenticate_admin!, only: [:lookup, :accept]

          request_params 'InvitationAcceptParams', action: :accept do |body|
            body.attribute :password, :string,
              description: 'Creates the account when the invitee has none yet. An existing account confirms it is theirs with it, unless the request is already signed in as that account.'
            body.attribute :password_confirmation, :string
            body.attribute :first_name, :string
            body.attribute :last_name, :string
          end

          rate_limit to: Spree::Api::Config[:rate_limit_login],
                     within: Spree::Api::Config[:rate_limit_window].seconds,
                     store: Rails.cache,
                     only: [:lookup, :accept],
                     with: -> { render_rate_limited(limit: Spree::Api::Config[:rate_limit_login]) }

          # GET /api/v3/admin/auth/invitations/:id/lookup?token=:token
          def lookup
            return unless load_invitation

            render json: Spree.api.admin_invitation_serializer.new(@invitation).serializable_hash
          end

          # POST /api/v3/admin/auth/invitations/:id/accept?token=:token
          def accept
            return unless load_invitation

            user = resolve_or_create_invitee(@invitation)
            return if performed?
            # Checked before accepting: a deactivated account gains no role.
            return render_account_deactivated if account_deactivated?(user)

            @invitation.invitee = user
            result = Spree.invitation_accept_workflow.call(invitation: @invitation)

            return render_service_error(result.error) unless result.success?

            refresh_token = Spree::RefreshToken.create_for(user, audience: JWT_AUDIENCE_ADMIN, request_env: request_env_for_token)
            set_refresh_cookie(refresh_token)
            render json: auth_response(user)
          end

          private

          # Token mismatch is treated identically to "not found" to avoid
          # leaking whether an ID exists.
          def load_invitation
            decoded_id = Spree::Invitation.decode_prefixed_id(params[:id])
            @invitation = Spree::Invitation.pending.not_expired.find_by(id: decoded_id, token: string_param(:token).to_s)

            unless @invitation
              render_error(
                code: ERROR_CODES[:record_not_found],
                message: 'Invitation not found, expired, or already accepted',
                status: :not_found
              )
              return false
            end

            true
          end

          # Email match between the invitation and any existing account is
          # implicit: we look the user up by `invitation.email`, never by a
          # client-supplied email. The token is the credential.
          def resolve_or_create_invitee(invitation)
            existing = invitation.invitee_account
            return create_new_invitee(invitation) unless existing

            # Someone already signed in as the invitee has proven who they are.
            authenticate_user
            return existing if current_user == existing

            authenticate_existing(existing)
          end

          def authenticate_existing(user)
            # Under the login lockout: otherwise this is an unthrottled way to
            # guess an existing account's password with an invitation token.
            verdict = Spree::Authentication::Lockout.check(user) { user.valid_password?(params[:password].to_s) }
            return user if verdict == :valid

            render_error(
              code: ERROR_CODES[:authentication_failed],
              message: 'Invalid password',
              status: :unauthorized
            )
            nil
          end

          def create_new_invitee(invitation)
            if string_param(:password).blank?
              render_error(
                code: ERROR_CODES[:parameter_missing],
                message: 'Password is required to create your account',
                status: :unprocessable_content
              )
              return nil
            end

            # A rejected sign-up (a weak password, a mismatched confirmation, an
            # email the store's own validations refuse) is answered with the
            # field errors, and the invitation stays pending.
            user = Spree.admin_user_class.new(signup_params(invitation))
            return user if user.save

            render_validation_error(user.errors)
            nil
          end

          def signup_params(invitation)
            params.permit(*declared_permitted_attributes).
              merge(email: invitation.email)
          end

          def auth_response(user)
            {
              token: generate_jwt(user, audience: JWT_AUDIENCE_ADMIN),
              user: admin_user_serializer.new(user, params: serializer_params).to_h
            }
          end

          def serializer_params
            {
              store: @invitation&.store || current_store,
              locale: current_locale,
              currency: current_currency,
              user: nil,
              includes: [],
              staff_records: true
            }
          end

          def admin_user_serializer
            Spree.api.admin_admin_user_serializer
          end

          def request_env_for_token
            {
              ip_address: request.remote_ip,
              user_agent: request.user_agent&.truncate(255)
            }
          end

          def jwt_expiration
            Spree::Api::Config[:admin_jwt_expiration]
          end
        end
      end
    end
  end
end
