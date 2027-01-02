module Spree
  module Api
    module V3
      module Admin
        class AllowedOriginsController < ResourceController
          include Spree::Api::V3::Admin::RoleGrantGuard

          # A credential, not a setting: an allowed origin can read every
          # admin's session through the cookie-authenticated refresh endpoint,
          # so the list is managed under the same scope as API keys.
          scoped_resource :api_keys

          # The API keys permission mints keys only within the caller's own
          # permissions, but a page on an allowed origin receives the session
          # of any admin who opens it. Changing the list therefore takes the
          # authority to mint an unrestricted credential: the admin role, or a
          # key with `write_all`. Removing an origin grants nothing, so it stays
          # with the API keys permission.
          before_action :require_unrestricted_caller!, only: [:create, :update]

          request_params :allowed_origin do |body|
            body.attribute :origin, :string,
              required: true, on: :create,
              example: 'https://admin.example.com',
              description: 'Origin to allow in admin CORS preflight checks: a bare `scheme://host[:port]` (no path, query or fragment) using `http` or `https`.'
          end

          protected

          def model_class
            Spree::AllowedOrigin
          end

          def serializer_class
            Spree.api.admin_allowed_origin_serializer
          end

          def permitted_params
            params.permit(*permitted_attributes)
          end

          private

          def require_unrestricted_caller!
            return if caller_holds_admin_role?

            render_error(
              code: ERROR_CODES[:access_denied],
              message: 'Only a store admin can change allowed origins',
              status: :forbidden
            )
          end
        end
      end
    end
  end
end
