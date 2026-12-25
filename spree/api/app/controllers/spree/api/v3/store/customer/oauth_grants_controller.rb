module Spree
  module Api
    module V3
      module Store
        module Customer
          # The applications a customer connected to their account in this
          # store, for the storefront's Connected apps page.
          class OauthGrantsController < ResourceController
            prepend_before_action :require_authentication!
            skip_before_action :set_resource
            before_action :require_current_credential!

            # The agent may have refreshed its token since the list was read,
            # so an ended token still names the connection to cut off.
            def destroy
              tokens.find_by_prefix_id!(params[:id]).revoke_connection!
              head :no_content
            end

            protected

            def model_class
              Spree::OauthAccessToken
            end

            def serializer_class
              Spree.api.oauth_grant_serializer
            end

            def set_parent
              @parent = current_user
            end

            # One row per application: a refresh leaves the token before it
            # live until the new one is used.
            def scope
              live = tokens.where(revoked_at: nil)
              live.where(id: live.group(:application_id).select('MAX(id)')).order(created_at: :desc)
            end

            def collection_includes
              [:application]
            end

            private

            # A session from before the account changed hands must not see or
            # end what its owner connected since.
            def require_current_credential!
              return if jwt_for_current_password?

              render_error(
                code: ErrorHandler::ERROR_CODES[:authentication_required],
                message: authentication_required_message,
                status: :unauthorized
              )
            end

            def tokens
              Spree::OauthAccessToken.for_store(current_store).by_resource_owner(@parent)
            end
          end
        end
      end
    end
  end
end
