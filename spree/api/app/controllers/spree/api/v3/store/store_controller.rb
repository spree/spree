module Spree
  module Api
    module V3
      module Store
        # Exposes the store the request resolved to, so a storefront can render
        # its name, branding and default SEO metadata in the requested locale.
        class StoreController < Store::BaseController
          # A gated storefront still needs its name, logo and page metadata on
          # its sign-in wall. Every field here is public by nature, apart from
          # the custom fields (see #expand_list).
          allow_guest_storefront_access!

          # GET /api/v3/store/store
          def show
            render json: serialize_resource(current_store)
          end

          protected

          def serializer_class
            Spree.api.store_serializer
          end

          # Custom fields hold what the merchant chose to write, so a storefront
          # that asks for a sign-in keeps them until the shopper has signed in.
          def expand_list
            return super if try_spree_current_user.present? || !current_channel&.storefront_login_required?

            super.reject { |name| name.split('.').first == 'custom_fields' }
          end
        end
      end
    end
  end
end
