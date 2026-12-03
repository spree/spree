module Spree
  module Api
    module V3
      module Store
        # The store's brands, read-only. Every brand is listed, including one
        # with no product on the request's channel yet: a brand holds no
        # stock and no price, so there is nothing about it to hide.
        class BrandsController < ResourceController
          include Spree::Api::V3::HttpCaching

          protected

          def model_class
            Spree::Brand
          end

          def serializer_class
            Spree.api.brand_serializer
          end

          # By prefixed ID, slug, or a slug the brand used before, so a
          # storefront can route `/brands/bosch` without holding an id. The
          # response carries the current slug, so a storefront compares it
          # and redirects. Never by raw database id, which `friendly.find`
          # would fall back to.
          def find_resource
            id = params[:id].to_s
            return scope.find_by_prefix_id!(id) if model_class.decode_own_prefixed_id(id)

            scope.friendly.find_by_friendly_id(id)
          end

          # Alphabetical unless the caller sorts.
          def apply_collection_sort(collection)
            return super if sort_param.present?

            collection.alphabetical
          end
        end
      end
    end
  end
end
