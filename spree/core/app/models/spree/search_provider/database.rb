module Spree
  module SearchProvider
    class Database < Base
      CUSTOM_SORT_SCOPES = {
        'price' => :ascend_by_price,
        '-price' => :descend_by_price,
        'best_selling' => :by_best_selling,
        'available_on' => [:by_available_on, :asc],
        '-available_on' => [:by_available_on, :desc]
      }.freeze

      def search_and_filter(scope:, query: nil, filters: {}, sort: nil, page: 1, limit: 25)
        filters = filters.is_a?(Hash) ? filters.dup : {}
        filter_sort = extract_filter_sort(filters)
        sort = sort.presence || filter_sort
        option_value_ids = filters.delete('with_option_value_ids') || filters.delete(:with_option_value_ids)
        # Which grouping a 'manual' (position) sort orders within. The in_category /
        # in_collection filter (applied just below) already JOINs and scopes that
        # grouping's position table, so we only need to know *which* grouping is
        # active
        grouping = manual_sort_grouping(filters)

        variants = option_filter_variants(filters)
        scope = apply_search_and_filters(scope, query: query, filters: filters)
        scope = scope.with_option_value_ids(Array(option_value_ids), variants: variants) if option_value_ids.present?

        # Total count (before sorting to avoid computed column conflicts with count)
        total = scope.distinct.count

        # Sorting + pagination
        # The id comes last so products that tie, or a list with no sort at all,
        # keep one order across pages. Without it PostgreSQL may return them
        # differently each time, repeating a product and skipping another.
        scope = apply_sort(scope, sort, grouping: grouping).order(Spree::Product.arel_table[:id].asc)
        page = [page.to_i, 1].max
        limit = limit.to_i.clamp(1, 100)
        products = scope.offset((page - 1) * limit).limit(limit)

        SearchResult.new(
          products: products,
          total_count: total,
          pagy: build_pagy(total, page, limit)
        )
      end

      def filters(scope:, query: nil, filters: {})
        filters = filters.is_a?(Hash) ? filters.dup : {}
        extract_filter_sort(filters)
        category = filters.delete('_category') || filters.delete(:_category)
        collection = filters.delete('_collection') || filters.delete(:_collection)
        option_value_ids = Array(filters.delete('with_option_value_ids') || filters.delete(:with_option_value_ids))
        variants = option_filter_variants(filters)

        # Apply text search + ransack filters (without option values)
        scope_before_options = apply_search_and_filters(scope, query: query, filters: filters)

        # Apply option value filters for the final scope
        scope_with_options = if option_value_ids.present?
                               scope_before_options.with_option_value_ids(option_value_ids, variants: variants)
                             else
                               scope_before_options
                             end

        filter_facets = build_facets(scope_with_options, category: category, sort_order: collection&.sort_order, option_value_ids: option_value_ids, scope_before_options: scope_before_options, variants: variants)
        filter_facets[:sort_options] = filter_facets[:sort_options] + custom_field_sort_options

        FiltersResult.new(
          filters: filter_facets[:filters],
          sort_options: filter_facets[:sort_options],
          default_sort: filter_facets[:default_sort],
          total_count: filter_facets[:total_count]
        )
      end

      private

      # Removes the price sorts from the filters and returns the sort they ask
      # for. Run as a filter, one adds columns to the select list that the
      # count cannot read.
      def extract_filter_sort(filters)
        sort = filter_sort(filters)
        filters.except!(*FILTER_SORTS.keys, *FILTER_SORTS.keys.map(&:to_sym))
        sort
      end

      def apply_search_and_filters(scope, query: nil, filters: {})
        scope = scope.search(query, store, audience: audience) if query.present?

        filters = filters.to_unsafe_h if filters.respond_to?(:to_unsafe_h)
        scope, filters = scope.with_custom_field_filters(filters, schema: custom_field_schema)

        ransack_filters = sanitize_filters(filters)
        if ransack_filters.present?
          search = scope.ransack(ransack_filters, auth_object: audience)
          scope = search.result(distinct: true)
        end

        scope
      end

      def build_pagy(count, page, limit)
        Pagy::Offset.new(count: count, page: page, limit: limit)
      end

      def build_facets(scope, category: nil, sort_order: nil, option_value_ids: [], scope_before_options: nil, variants: nil)
        return { filters: [], sort_options: built_in_sort_options, default_sort: 'manual', total_count: scope.distinct.count } unless defined?(Spree::Api::V3::FiltersAggregator)

        Spree::Api::V3::FiltersAggregator.new(
          scope: scope,
          currency: currency,
          category: category,
          sort_order: sort_order,
          option_value_ids: option_value_ids,
          scope_before_options: scope_before_options || scope,
          variants: variants
        ).call
      end

      def sanitize_filters(filters)
        return {} if filters.blank?

        filters = filters.to_unsafe_h if filters.respond_to?(:to_unsafe_h)
        filters.except('search', :search, '_category', :_category, '_collection', :_collection, 'with_option_value_ids', :with_option_value_ids)
      end

      def apply_sort(scope, sort, grouping: nil)
        # A category/collection page defaults to the merchant's manual (position)
        # order when `sort` is omitted — matching the `default_sort: 'manual'` the
        # filters endpoint advertises.
        sort = 'manual' if sort.blank? && grouping.present?
        return scope if sort.blank?

        return manual_sort(scope, grouping) if sort == 'manual'
        return scope if prices_hidden? && PRICE_SORTS.include?(sort)

        scope_method = CUSTOM_SORT_SCOPES[sort]
        if scope_method
          scope.reorder(nil).send(*scope_method)
        elsif (parsed = custom_field_schema.parse_sort(sort))
          apply_custom_field_sort(scope, parsed)
        else
          # Standard Ransack sort: 'name' → 'name asc', '-name' → 'name desc'
          ransack_sort = sort.split(',').map { |field|
            if field.start_with?('-')
              "#{field[1..]} desc"
            else
              "#{field} asc"
            end
          }.join(',')

          scope = without_filter_joins(scope) if scope.distinct_value
          search = scope.ransack({ s: ransack_sort }, auth_object: @audience)
          select_distinct_sort_columns(search.result.with_translation_fallback_order, search.sorts)
        end
      end

      # The same products, with the filters moved into a subquery. Left joined,
      # a filter on any variant's SKU lends its table to a sort on the default
      # variant's, which then repeats a product for each of its variants.
      def without_filter_joins(scope)
        scope.except(:joins, :left_outer_joins, :where, :references, :select, :order).
          where(id: scope.reorder(nil).reselect(:id))
      end

      # A filtered list is DISTINCT, and PostgreSQL refuses to order one by a
      # column outside its select list, such as the default variant's SKU. Only
      # columns that reach one record are carried, so no product repeats.
      def select_distinct_sort_columns(scope, sorts)
        return scope unless scope.distinct_value

        columns = sorts.select { |sort| sort.valid? && Spree::Product.ransack_path_to_one?(sort.name) }.map(&:attr)
        return scope if columns.empty?

        scope = scope.select(Spree::Product.arel_table[Arel.star]) if scope.select_values.empty?
        scope.select(*columns.each_with_index.map { |column, index| column.as("distinct_order_#{index}") })
      end

      # Which grouping a 'manual' sort orders within, inferred from the filter that
      # was applied (and therefore joined its position table). Only single-grouping
      # PLPs sort manually — in_categories (plural) has no single position axis.
      def manual_sort_grouping(filters)
        return :collection if filters.key?('in_collection') || filters.key?(:in_collection)
        return :category if filters.key?('in_category') || filters.key?(:in_category)

        nil
      end

      # 'manual' sort = the merchant's hand-set position within the grouping. The
      # in_category / in_collection filter already joined and scoped the position
      # table, so we just order by it — no re-resolution, no extra query. With no
      # grouping, 'manual' falls back to the unsorted scope (nothing to order by).
      def manual_sort(scope, grouping)
        case grouping
        when :collection
          # Flat: one product_collections row per product, so order by its position.
          # The filtered scope is DISTINCT and PostgreSQL requires ORDER BY columns
          # in the SELECT list, so select the position too.
          position = "#{Spree::ProductCollection.table_name}.position"
          scope.reorder(nil).
            select("#{Spree::Product.table_name}.*", position).
            order(Arel.sql("#{position} ASC"))
        when :category
          # Hierarchical: a product under a category AND its descendants has several
          # product_categories rows (in_category joins the whole subtree), so collapse
          # to MIN(position) grouped by product.
          position = "MIN(#{Spree::ProductCategory.table_name}.position)"
          scope.reorder(nil).
            select("#{Spree::Product.table_name}.*", "#{position} AS manual_position").
            group("#{Spree::Product.table_name}.id").
            order(Arel.sql("#{position} ASC"))
        else
          scope
        end
      end

      # Project the ORDER BY expression into the SELECT list so PostgreSQL
      # accepts it when DISTINCT is applied. Null-rank keeps products without
      # the custom_field last for both ASC and DESC.
      def apply_custom_field_sort(scope, parsed)
        definition = custom_field_schema.entry_for(parsed[:attribute])
        return scope unless definition

        products = Spree::Product.arel_table
        # Aliased so this join can't collide with the `filter_cf` correlated
        # subquery when a cf_* filter and a cf_* sort are combined.
        custom_fields = Spree::CustomField.arel_table.alias('sort_cf')

        sort_expr = Spree::Product.custom_field_value_expression(custom_fields[:value], definition.field_type)
        # NULL-rank so products missing the custom_field sort last (Meilisearch parity).
        # Projected as cf_sort_missing because PostgreSQL rejects (alias IS NULL) in ORDER BY.
        null_rank = sort_expr.eq(nil)

        direction = parsed[:direction] == 'desc' ? :desc : :asc

        join = products.
               outer_join(custom_fields).
               on(
                 custom_fields[:resource_type].eq('Spree::Product').
                 and(custom_fields[:resource_id].eq(products[:id])).
                 and(custom_fields[:custom_field_definition_id].eq(definition.id))
               ).
               join_sources

        scope.
          joins(join).
          select(products[Arel.star]).
          select(Arel::Nodes::As.new(sort_expr, Arel.sql('cf_sort_value'))).
          select(Arel::Nodes::As.new(null_rank, Arel.sql('cf_sort_missing'))).
          reorder(Arel.sql('cf_sort_missing').asc, sort_expr.public_send(direction))
      end

      def built_in_sort_options
        %w[price -price best_selling name -name -available_on available_on].map { |id| { id: id, label: nil } }
      end

      def custom_field_sort_options
        custom_field_schema.sort_options
      end
    end
  end
end
