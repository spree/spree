# frozen_string_literal: true

module Spree
  module Api
    module V3
      module Store
        module Customer
          class PasswordResetsController < Store::BaseController
            include Spree::Api::V3::AllowedRedirectUrl

            allow_guest_storefront_access!
            rate_limit to: Spree::Api::Config[:rate_limit_password_reset],
                       within: Spree::Api::Config[:rate_limit_window].seconds,
                       store: Rails.cache,
                       by: :client_ip,
                       with: -> { render_rate_limited(limit: Spree::Api::Config[:rate_limit_password_reset]) }
            rate_limit_per_server_key 'password_reset'

            skip_before_action :authenticate_user

            request_params 'RequestPasswordResetParams', action: :create do |body|
              body.attribute :email, :string,
                required: true,
                format: :email,
                example: 'customer@example.com',
                description: 'The email of the account to reset.'
              body.attribute :redirect_url, :string,
                format: :uri,
                example: 'https://myshop.com/reset-password',
                description: "Where the reset link sends the customer. Ignored unless it matches one of the store's allowed origins."
            end

            request_params 'ResetPasswordParams', action: :update do |body|
              body.attribute :password, :string, required: true, example: 'newsecurepassword'
              body.attribute :password_confirmation, :string, required: true, example: 'newsecurepassword'
            end

            # POST /api/v3/store/password_resets
            def create
              user = current_store.customers.lookup_by_email(params[:email])

              if user
                event_name = 'customer.password_reset_requested'
                payload = user.event_payload_for(
                  event_name,
                  reset_token: user.generate_token_for(:password_reset), store: current_store, redirect_url: validated_redirect_url
                )
                user.publish_event(event_name, payload)
              end

              # Always return 202 to prevent email enumeration
              render json: { message: I18n.t('spree.api.password_reset_requested') }, status: :accepted
            end

            # PATCH /api/v3/store/password_resets/:id
            def update
              user = current_store.customers.find_by_password_reset_token(params[:id])

              unless user
                return render_error(
                  code: ERROR_CODES[:password_reset_token_invalid],
                  message: I18n.t('spree.api.password_reset_token_invalid'),
                  status: :unprocessable_content
                )
              end

              # The address the link was sent to: the token dies with it.
              emailed_address = user.email
              password = string_param(:password)
              # Without this a reset link could clear the password, or sign in
              # without setting one: the model only validates a password it is given.
              if password.blank?
                user.errors.add(:password, :blank)
                return render_errors(user.errors)
              end

              # The confirmation goes in as sent: a malformed one has to fail to
              # match, where a nil one would skip the check.
              if user.update(password: password, password_confirmation: params[:password_confirmation])
                jwt = generate_jwt(user)
                # Kill every existing session before minting the new one —
                # a stolen refresh token must not survive a password reset.
                Spree::RefreshToken.revoke_all_for(user)
                refresh_token = Spree::RefreshToken.create_for(user, audience: JWT_AUDIENCE_STORE, request_env: request_env_for_token)
                user.publish_event('customer.password_reset')
                Spree.customer_confirm_email_workflow.call(customer: user, email: emailed_address)

                render json: {
                  token: jwt,
                  refresh_token: refresh_token.token,
                  user: serializer_class.new(user, params: serializer_params).to_h
                }
              else
                render_errors(user.errors)
              end
            end

            protected

            def serializer_class
              Spree.api.customer_serializer
            end

            def serializer_params
              {
                store: current_store,
                locale: current_locale,
                currency: current_currency,
                user: nil,
                includes: []
              }
            end
          end
        end
      end
    end
  end
end
