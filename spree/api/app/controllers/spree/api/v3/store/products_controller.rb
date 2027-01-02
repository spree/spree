module Spree
  module Api
    module V3
      module Store
        class ProductsController < ResourceController
          include Spree::Api::V3::HttpCaching
          include Spree::Api::V3::Store::PermalinkLookup
          include Spree::Api::V3::Store::SearchProviderSupport
          include Spree::Api::V3::Store::StorefrontProducts

          resolves_buying_company!

          MAX_IDS = 100

          def index
            if requested_ids.size > MAX_IDS
              return render_error(
                code: ERROR_CODES[:parameter_invalid],
                message: I18n.t('spree.api.errors.too_many_ids', count: MAX_IDS),
                status: :bad_request
              )
            end

            super
          end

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

          # Each product links to the storefront, which can be connected or
          # moved without touching a product.
          def cache_extra_fragments
            [Spree::Current.storefront_origin, requested_ids.presence&.join(',')]
          end

          # A product's id or permalink first, so a slug always finds its own
          # product. Otherwise a variant's id finds the product it belongs
          # to, so a link or an agent holding only the variant reads it.
          def find_resource
            find_product!(scope, params[:id])
          end

          def find_product!(records, id)
            find_by_id_or_permalink!(records, id)
          rescue ActiveRecord::RecordNotFound
            variant_id = Spree::Variant.decode_own_prefixed_id(id.to_s)
            raise unless variant_id

            records.find_by(id: Spree::Variant.where(id: variant_id).select(:product_id)) || raise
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
            return products_by_ids if requested_ids.any?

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

          # Read straight from the database rather than the search provider:
          # an index may lag behind or drop ids it cannot filter by. Search,
          # filters, sort and paging do not apply.
          def products_by_ids
            resolved = resolve_product_ids(requested_ids)
            product_ids = resolved.values_at(*requested_ids).compact.uniq
            found = scope.includes(collection_includes).where(id: product_ids).index_by(&:id)

            @matched_ids = resolved.filter_map { |id, product_id| [id, found[product_id].prefixed_id] if found[product_id] }.to_h
            @collection = product_ids.filter_map { |id| found[id] }
            @pagy = Pagy::Offset.new(count: @collection.size, page: 1, limit: [@collection.size, 1].max)
            @collection
          end

          # The lookup `find_product!` makes for one id, in the same order of
          # precedence, made for every id in a fixed number of queries.
          def resolve_product_ids(ids)
            records = scope.unscope(:includes)
            locales = [Mobility.locale, current_store.default_locale.to_sym].uniq
            found = {}
            unresolved = -> { ids - found.keys }

            by_id = ids.index_with { |id| Spree::Product.decode_own_prefixed_id(id) }.compact
            visible = records.where(id: by_id.values).pluck(:id).to_set
            by_id.each { |id, product_id| found[id] = product_id if visible.include?(product_id) }

            slug_column = records.friendly_id_config.slug_column
            current_slugs = ->(slugs) { records.i18n.where(slug_column => slugs).to_h { |product| [product.public_send(slug_column), product.id] } }
            old_slugs = ->(slugs) { records.from_permalink_history(slugs).transform_values(&:id) }
            [current_slugs, old_slugs].each do |lookup|
              locales.each do |locale|
                Mobility.with_locale(locale) { found.reverse_merge!(lookup.call(unresolved.call)) }
              end
            end

            by_variant = unresolved.call.index_with { |id| Spree::Variant.decode_own_prefixed_id(id) }.compact
            variant_products = Spree::Variant.where(id: by_variant.values).pluck(:id, :product_id).to_h
            visible = records.where(id: variant_products.values).pluck(:id).to_set
            by_variant.each do |id, variant_id|
              product_id = variant_products[variant_id]
              found[id] = product_id if visible.include?(product_id)
            end

            found
          end

          # Which product each id found, since a variant id or an old slug
          # does not say so on its own.
          def collection_meta(collection)
            @matched_ids ? super.merge(ids: @matched_ids) : super
          end

          # Product ids, variant ids or handles, as `GET products/:id` takes.
          def requested_ids
            @requested_ids ||= begin
              ids = params[:ids]
              ids = ids.split(',') if ids.is_a?(String)
              Array.wrap(ids).grep(String).map(&:strip).compact_blank
            end
          end
        end
      end
    end
  end
end
