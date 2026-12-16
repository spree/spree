module Spree
  module Api
    module V3
      module Admin
        # The permission catalog discovery endpoint — the vocabulary the role
        # editor and the API-key scope picker render. It is vocabulary, not
        # data, so any authenticated admin credential may read it (same class
        # of exemption as `/tags`).
        #
        # Staff keys by default: a store role and a secret key are owned by
        # the store, and a key another audience holds (a seller's own profile
        # or books) would render as an option that fails validation the moment
        # it is picked. `audience=seller` lists what a seller role may hold,
        # for the seller role editor.
        class PermissionsController < Admin::BaseController
          skip_scope_check!

          AUDIENCES = %w[store seller].freeze

          # GET /api/v3/admin/permissions
          def index
            audience = params[:audience].presence || Spree::PermissionConfiguration::STAFF_AUDIENCE.to_s
            unless AUDIENCES.include?(audience)
              return render_error(
                code: ERROR_CODES[:invalid_request],
                message: I18n.t('spree.permissions_unknown_audience', audiences: AUDIENCES.join(', ')),
                status: :unprocessable_content
              )
            end

            entries = paginate_whole(Spree.permissions.entries(audience: audience.to_sym))

            render json: {
              data: entries.map { |entry| serializer_class.new(entry).to_h },
              meta: collection_meta(entries)
            }
          end

          private

          def serializer_class
            Spree.api.admin_permission_serializer
          end
        end
      end
    end
  end
end
