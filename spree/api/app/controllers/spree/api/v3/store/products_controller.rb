module Spree
  module Api
    module V3
      module Store
        class ProductsController < ResourceController
          include Spree::Api::V3::HttpCaching
          include Spree::Api::V3::Store::PermalinkLookup
          include Spree::Api::V3::Store::SearchProviderSupport
          include Spree::Api::V3::Store::StorefrontProducts

          protected

          def additional_sort_fields
            Spree::SearchProvider::Base::SORT_FIELDS
          end

          def custom_field_filters?
            true
          end

          def model_class
            Spree::Product
          end

          def serializer_class
            Spree.api.product_serializer
          end

          # A variant's id finds the product it belongs to, so a link or an
          # agent holding only the variant reads the whole product.
          # Each product links to the storefront, which can be connected or
          # moved without touching a product.
          def cache_extra_fragments
            [Spree::Current.storefront_origin]
          end

          def find_resource
            # A variant's id answers with its product. A slug can look like
            # one, so anything that finds no product is read as a slug.
            variant_id = Spree::Variant.decode_own_prefixed_id(params[:id].to_s)
            product = scope.find_by(id: Spree::Variant.where(id: variant_id).select(:product_id)) if variant_id

            product || find_by_id_or_permalink!(scope, params[:id])
          end

          # Catalog narrowing for the buyer: their company's effective
          # catalogs, their group's, or the channel default — union of
          # assortments, resolved in one place
          # (docs/plans/6.0-b2b-companies-and-catalogs.md).
          def scope
            storefront_products(super)
          end

          # these scopes are not automatically picked by ar_lazy_preload gem and we need to explicitly include them
          def scope_includes
            [
              # `seller` is declared on both sides rather than left to lazy
              # preloading: the buy box asks every variant who is selling it,
              # and a variant with no seller of its own asks its product — so a
              # listing would otherwise depend on ambient behaviour to avoid an
              # N+1 on whichever of the two answers.
              :seller,
              {
                product_publications: [],
                primary_media: [attachment_attachment: :blob, poster_attachment: :blob],
                default_variant: [:prices, stock_levels: [:stock_location, :active_stock_reservations]],
                variants: [:prices, :seller, stock_levels: [:stock_location, :active_stock_reservations]]
              }
            ]
          end

          # Override collection to use search provider.
          # The provider handles search, filtering, sorting, pagination, and returns a Pagy object.
          def collection
            return @collection if @collection.present?

            result = search_provider.search_and_filter(
              scope: scope.includes(collection_includes).preload_associations_lazily,
              query: search_query,
              filters: search_filters,
              sort: sort_param,
              page: page,
              limit: limit
            )

            @pagy = result.pagy
            @collection = result.products
          end
        end
      end
    end
  end
end
