module Spree
  module Api
    module V3
      module Store
        module Products
          class FiltersController < Store::BaseController
            include Spree::Api::V3::Store::SearchProviderSupport
            include Spree::Api::V3::Store::StorefrontProducts

            def index
              json = Rails.cache.fetch(filters_cache_key, expires_in: 15.minutes) do
                result = search_provider.filters(
                  scope: filters_scope,
                  query: search_query,
                  filters: provider_filters
                )

                serialize_resource(result)
              end

              render json: json
            end

            protected

            def serializer_class
              Spree.api.product_filters_serializer
            end

            private

            def filters_cache_key
              products_table = Spree::Product.table_name
              stats = storefront_products.
                        pick(Arel.sql("MAX(#{products_table}.updated_at)"), Arel.sql("COUNT(DISTINCT #{products_table}.id)"))
              max_updated = stats&.first&.to_i
              product_count = stats&.last || 0

              parts = [
                'spree/api/v3/store/filters',
                current_store.id,
                # Both decide which products are listed, which a matching count and timestamp cannot tell apart.
                current_channel&.id,
                current_market&.id,
                current_currency,
                current_locale,
                (hide_prices? ? 'prices_hidden' : nil),
                (current_store.preferred_show_products_without_price ? 'unpriced_shown' : nil),
                buyer_catalog_fragment,
                category&.cache_key_with_version,
                collection&.cache_key_with_version,
                # An unresolved category or collection narrows to nothing; never share the store-wide entry.
                ('category_unresolved' if params[:category_id].present? && category.nil?),
                ('collection_unresolved' if params[:collection_id].present? && collection.nil?),
                # The category facet offers only the categories this channel shows.
                storefront_categories_version,
                search_query,
                search_filters&.sort_by(&:first)&.to_json,
                max_updated,
                product_count,
                search_provider.custom_field_schema.schema_version,
                # A provider with its own index answers from it, and its index
                # can catch up after the products changed.
                search_provider.index_version
              ]

              parts.compact.join('/')
            end

            # The buyer's catalogs partition the cache: a facet payload built
            # for one assortment must not be served to a buyer who sees
            # another, or it would describe products their listing never
            # returns.
            def buyer_catalog_fragment
              catalogs = Spree::Catalog.for_buyer(store: current_store, customer: current_user, channel: current_channel)
              return if catalogs.empty?

              # Versioned, since adding or removing a product touches the
              # catalog without touching the product count or timestamps.
              catalogs.map(&:cache_key_with_version).sort.join('/')
            end

            def filters_scope
              # Mirror ProductsController#scope so facet counts describe the
              # same product set the listing returns (coming-soon pre-orders
              # included) — narrowed to the buyer's catalogs like the listing.
              scope = storefront_products
              # An unpublished category or collection narrows to nothing, never to the whole store.
              scope = category.present? ? scope.in_category(category) : scope.none if params[:category_id].present?
              scope = collection.present? ? scope.in_collection(collection) : scope.none if params[:collection_id].present?
              scope
            end

            # A provider that counts in its own index reads the page from here,
            # not from the scope, so an unresolved one has to filter to nothing too.
            def provider_filters
              filters = (search_filters || {}).merge('_category' => category, '_collection' => collection)
              filters['in_category'] = Spree::Category.prefixed_id_for(0) if params[:category_id].present? && category.nil?
              filters['in_collection'] = Spree::Collection.prefixed_id_for(0) if params[:collection_id].present? && collection.nil?
              filters
            end

            def category
              category_id = params[:category_id]
              @category ||= category_id.present? ? storefront_categories.find_by_param(category_id) : nil
            end

            def collection
              collection_id = params[:collection_id]
              @collection ||= collection_id.present? ? storefront_collections.find_by_param(collection_id) : nil
            end
          end
        end
      end
    end
  end
end
