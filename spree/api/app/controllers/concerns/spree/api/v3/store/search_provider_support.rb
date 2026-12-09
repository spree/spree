module Spree
  module Api
    module V3
      module Store
        module SearchProviderSupport
          extend ActiveSupport::Concern
          include Spree::Api::V3::Store::StorefrontVisibility

          # Matches `*_id_in`/`id_eq`/etc. and the bare `id_in`/`id_eq` on
          # the resource's primary key. Mirrors the regex on
          # `ResourceController` — duplicated here because `FiltersController`
          # extends `Store::BaseController`, not `ResourceController`, and
          # would otherwise NoMethodError on `decode_prefixed_id_predicates`.
          # Requires a Ransack-predicate suffix so we don't match scope
          # names like `with_option_value_ids` (which handle their own
          # prefix decoding).
          RANSACK_ID_PREDICATE_RE = /(?:\A|_)id(?:s)?_(?:eq|not_eq|in|not_in|lt|lteq|gt|gteq)\z/.freeze

          private

          def search_query
            search_params['search']
          end

          def search_filters
            return @search_filters if defined?(@search_filters)

            q = search_params
            # Decode Stripe-style prefixed IDs in `*_id_in`/`id_eq`/etc. so
            # SPA + storefront filters can pass `prod_…` keys; the search
            # provider hands the filter hash straight to Ransack on the
            # underlying scope, which expects raw integer IDs.
            filters = decode_prefixed_id_predicates(drop_multiparameter_keys(q.except('search')))
            if filters['in_collection'].present? && !published_collection?(filters['in_collection'])
              filters['in_collection'] = Spree::Collection.prefixed_id_for(0)
            end
            filters = keep_published_categories(filters)
            @search_filters = scope_category_predicates(filters).presence
          end

          # Ransack folds a `key(1)` parameter into `key` while it builds the
          # search, after the checks here have run, so `in_collection(1)` would
          # skip the publication check. No Store API filter uses that form.
          def drop_multiparameter_keys(filters)
            filters.each_with_object({}) do |(key, value), kept|
              next if key.to_s.include?('(')

              kept[key] = value.is_a?(Hash) ? drop_multiparameter_keys(value) : value
            end
          end

          # A collection not published on this channel filters to nothing,
          # as its own endpoints answer 404.
          def published_collection?(collection_id)
            storefront_collections.find_by_param(collection_id).present?
          end

          # A category not published on this channel filters to nothing, as
          # its own endpoints answer 404. `in_categories` keeps the published
          # ones of its list.
          def keep_published_categories(filters)
            keys = %w[in_category in_taxon in_categories].select { |key| filters[key].present? }
            return filters if keys.empty?

            requested = keys.flat_map { |key| Array(filters[key]).map(&:to_s) }
            decoded = requested.index_with { |category_id| Spree::Category.decode_prefixed_id(category_id) || category_id }
            published = storefront_categories.where(id: decoded.values).ids.to_set(&:to_s)
            nothing = Spree::Category.prefixed_id_for(0)

            keys.each_with_object(filters) do |key, kept|
              shown = Array(filters[key]).select { |category_id| published.include?(decoded[category_id.to_s].to_s) }
              kept[key] = key == 'in_categories' ? shown.presence || [nothing] : shown.first || nothing
            end
          end

          # A predicate on a product's categories (`categories_name_cont`)
          # reads the categories this channel shows and no others
          # (Spree::Product.storefront_ransackable_association_aliases). Only
          # where a predicate names an association: at the start of the key or
          # after a combinator, so a custom field called `categories` is left alone.
          def scope_category_predicates(filters)
            aliases = Spree::Product.storefront_ransackable_association_aliases
            pattern = /(\A|_or_|_and_)(#{Regexp.union(aliases.keys)})_/

            case filters
            when Hash
              filters.each_with_object({}) do |(key, value), scoped|
                scoped_key = key.to_s.gsub(pattern) { "#{Regexp.last_match(1)}#{aliases[Regexp.last_match(2)]}_" }
                scoped[scoped_key] = scope_category_predicates(value)
              end
            when Array then filters.map { |value| scope_category_predicates(value) }
            else filters
            end
          end

          # A `q` sent as anything but a hash (`q=foo`) filters nothing.
          def search_params
            q = params[:q]
            q.respond_to?(:to_unsafe_h) ? q.to_unsafe_h : {}
          end

          def search_provider
            # The provider is told who searches rather than handed their product
            # ids: it resolves the buyer's catalogs the way the listing does.
            @search_provider ||= Spree.search_provider.constantize.new(current_store).tap do |provider|
              provider.customer = current_user if provider.respond_to?(:customer=)
            end
          end

          def decode_prefixed_id_predicates(hash)
            return hash unless hash.is_a?(Hash)

            hash.each_with_object({}) do |(key, value), result|
              result[key] = if ransack_id_predicate?(key)
                              Array(value).map { |v| Spree::PrefixedId.prefixed_id?(v) ? Spree::PrefixedId.decode_prefixed_id(v) || v : v }.then { |arr|
                                value.is_a?(Array) ? arr : arr.first
                              }
                            elsif value.is_a?(Hash)
                              decode_prefixed_id_predicates(value)
                            else
                              value
                            end
            end
          end

          def ransack_id_predicate?(key)
            RANSACK_ID_PREDICATE_RE.match?(key.to_s)
          end
        end
      end
    end
  end
end
