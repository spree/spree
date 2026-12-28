module Spree
  module Api
    module V3
      module Admin
        # The roles the marketplace defines for its sellers' teams
        # (docs/plans/6.2-seller-permissions.md). Each seller holds a role
        # linked to each of these, which reads its name, description and
        # permissions from here.
        class SellerRolesController < ResourceController
          scoped_resource :sellers

          before_action :ensure_owner_role, only: [:index, :create]
          before_action :set_resource, only: [:show, :update, :destroy, :link_sellers]

          request_params :seller_role do |body|
            body.attribute :name, :string, required: true, on: :create, example: 'Catalog'
            body.attribute :description, :string, nullable: true, example: 'Lists products and keeps stock up to date.'
            body.attribute :permissions, :array, of: :string,
                                                 example: %w[write_products write_stock],
                                                 description: 'Permission keys from `GET /admin/permissions?audience=seller`.'
            body.attribute :all_permissions, :boolean,
                           description: 'Owner role only: hold every permission sellers may hold, including ones added later. ' \
                                        'When true, `permissions` is ignored.'
          end

          # POST /api/v3/admin/seller_roles/:id/link_sellers
          #
          # Links every seller whose role is not linked to this one yet. For
          # the Owner role this gives a narrowed owner back what was taken
          # away: list them first with `GET .../unlinked_sellers`.
          def link_sellers
            authorize_resource!(@resource, :update)

            @resource.link_sellers!
            render json: serialize_resource(@resource.reload)
          end

          protected

          def model_class
            Spree::SellerRole
          end

          def serializer_class
            Spree.api.admin_seller_role_serializer
          end

          def scope
            super.order(owner: :desc, name: :asc)
          end

          private

          # The Owner role exists before anything else, so it is always
          # listed and no other role can take its name.
          def ensure_owner_role
            Spree::SellerRole.owner_for(current_store)
          end
        end
      end
    end
  end
end
