module Spree
  module ProductScopes
    extend ActiveSupport::Concern

    included do
      scope :ascend_by_updated_at, -> { order("#{Product.quoted_table_name}.updated_at ASC") }
      scope :descend_by_updated_at, -> { order("#{Product.quoted_table_name}.updated_at DESC") }
      scope :ascend_by_name, -> { order("#{Product.quoted_table_name}.name ASC") }
      scope :descend_by_name, -> { order("#{Product.quoted_table_name}.name DESC") }

      # Price sorting scopes that use a derived table JOIN to get prices across all variants.
      # These ensure products are matched on any of their variants' prices.
      # Only the prices a listing shows count: base prices in the current
      # currency. A price list's rows are for its own buyers, and another
      # currency's amounts are not comparable.
      #
      # Uses Arel::Nodes::As for select expressions so that:
      # - PG allows ORDER BY with DISTINCT (expressions must appear in SELECT list)
      # - Mobility's select_for_count can safely call .right on all select_values
      scope :ascend_by_price, -> {
        price_agg_sql = Price.base_prices.non_zero.with_currency(Spree::Current.currency).joins(:variant)
                            .select("#{Variant.table_name}.product_id AS product_id, MIN(#{Price.table_name}.amount) AS agg_price")
                            .group("#{Variant.table_name}.product_id")
                            .to_sql

        # Above any price decimal(19,4) holds, so an unpriced product sorts last.
        price_expr = Arel.sql('COALESCE(price_agg.agg_price, 1000000000000000)')

        joins("LEFT JOIN (#{price_agg_sql}) AS price_agg ON price_agg.product_id = #{Product.table_name}.id").
          select("#{Product.table_name}.*").
          select(Arel::Nodes::As.new(price_expr, Arel.sql('min_price'))).
          order(price_expr.asc)
      }

      scope :descend_by_price, -> {
        price_agg_sql = Price.base_prices.non_zero.with_currency(Spree::Current.currency).joins(:variant)
                            .select("#{Variant.table_name}.product_id AS product_id, MAX(#{Price.table_name}.amount) AS agg_price")
                            .group("#{Variant.table_name}.product_id")
                            .to_sql

        price_expr = Arel.sql('COALESCE(price_agg.agg_price, 0)')

        joins("LEFT JOIN (#{price_agg_sql}) AS price_agg ON price_agg.product_id = #{Product.table_name}.id").
          select("#{Product.table_name}.*").
          select(Arel::Nodes::As.new(price_expr, Arel.sql('max_price'))).
          order(price_expr.desc)
      }

      # A nil bound leaves that side open. Counts the prices a listing shows, as
      # the price sorts above do.
      #
      # Prices are joined here, never left to the caller: an export preloads
      # prices, and naming their table without a join makes Rails fold every
      # preload into one query, multiplying variants, prices and pictures. A
      # join rather than a subquery, so bounds from two filters used together
      # apply to the same price.
      #
      # Joined under a name of its own: sharing the variants table would take
      # that name from a Ransack filter on a variant's SKU, and sharing the
      # prices table would replace the currency +available+ was asked for.
      #
      # Bounds stop just outside what a price can be: written out as a number,
      # "1e1000000000" from a request would take all the memory there is.
      scope :price_between, ->(low, high) {
        low, high = [low, high].map do |bound|
          amount = Price.type_for_attribute(:amount).cast(bound)
          amount.clamp(-1, Price::MAXIMUM_AMOUNT + 1) unless amount.nil? || amount.nan?
        end
        listed = Price.arel_table.alias('listed_prices')
        listed_sql = Variant.joins(:prices).merge(Price.base_prices.with_currency(Spree::Current.currency)).
                     select(:product_id, Price.arel_table[:amount]).distinct.to_sql
        source = Arel::Nodes::TableAlias.new(Arel.sql("(#{listed_sql})"), listed.name)
        on_product = Arel::Nodes::On.new(listed[:product_id].eq(arel_table[:id]))

        joins(Arel::Nodes::InnerJoin.new(source, on_product)).where(listed[:amount].between(low..high)).distinct
      }

      # Needs the variants and stock levels tables joined by the caller.
      # @deprecated Use +in_stock_or_backorderable+. Will be removed in Spree 6.5.
      scope :in_stock_or_backorderable_condition, -> {
        Spree::Deprecation.warn(
          'Spree::Product.in_stock_or_backorderable_condition is deprecated and will be removed in Spree 6.5. ' \
          'Use Spree::Product.in_stock_or_backorderable instead.'
        )

        where(
          "#{Variant.table_name}.track_inventory = ? OR (#{StockLevel.table_name}.count_on_hand - #{StockLevel.table_name}.allocated_count) > ? OR #{StockLevel.table_name}.backorderable = ?",
          false, 0, true
        )
      }

      # Ransack calls with '1' to activate, '0' or nil to skip
      # In Ruby code: in_stock(true) for in-stock, in_stock(false) for out-of-stock
      #
      # What a shopper can buy now, as +#in_stock?+ reads it: stock on a
      # discontinued variant does not count.
      def self.in_stock(in_stock = true)
        if in_stock == '0' || !in_stock
          all
        else
          where(id: product_ids_of(stocked_variants_on_sale))
        end
      end

      # To the second, as +Variant#discontinued?+ reads it, so the filter and
      # the product's own +in_stock+ agree in the minute a variant ends.
      def self.stocked_variants_on_sale
        discontinue_on = Variant.arel_table[:discontinue_on]
        Variant.in_stock_or_backorderable.where(discontinue_on.eq(nil).or(discontinue_on.gt(Time.current)))
      end
      private_class_method :stocked_variants_on_sale

      # A subquery rather than a join, so a product with several matching
      # variants or stock levels is returned once. Without NULLs, which would
      # make +out_of_stock+'s NOT IN match nothing.
      def self.product_ids_of(variants)
        variants.where.not(product_id: nil).select(:product_id)
      end
      private_class_method :product_ids_of

      scope :price_lte, ->(price) {
        price_between(nil, price)
      }

      scope :price_gte, ->(price) {
        price_between(price, nil)
      }

      def self.out_of_stock(out_of_stock = true)
        if out_of_stock == '0' || !out_of_stock
          all
        else
          where.not(id: product_ids_of(stocked_variants_on_sale))
        end
      end

      def self.backorderable
        where(id: product_ids_of(Variant.backorderable))
      end

      def self.in_stock_or_backorderable
        where(id: product_ids_of(Variant.in_stock_or_backorderable))
      end

      # This scope selects products in taxon AND all its descendants
      # If you need products only within one taxon use
      #
      #   Spree::Product.joins(:taxons).where(Taxon.table_name => { id: taxon.id })
      #
      # If you're using count on the result of this scope, you must use the
      # `:distinct` option as well:
      #
      #   Spree::Product.in_taxon(taxon).count(distinct: true)
      scope :in_taxon, ->(taxon) {
        taxon = Spree::Category.find_by_prefix_id(taxon) if taxon.is_a?(String)
        next none if taxon.nil?

        joins(:product_categories).
          where("#{Spree::ProductCategory.table_name}.category_id" => taxon.cached_self_and_descendants_ids).distinct
      }

      # Products in a category AND all its descendants.
      # Accepts a Category record or a prefixed ID string (e.g. 'ctg_xxx').
      def self.in_category(category_or_id)
        category = category_or_id.is_a?(String) ? Spree::Category.find_by_prefix_id(category_or_id) : category_or_id
        return none unless category

        in_taxon(category)
      end

      # Products in ANY of the given categories (OR logic), each including descendants.
      # Accepts an array of Category records, prefixed ID strings, or a mix.
      def self.in_categories(*categories_or_ids)
        categories_or_ids = categories_or_ids.flatten.compact
        return none if categories_or_ids.empty?

        ids, records = categories_or_ids.partition { |c| c.is_a?(String) }
        if ids.any?
          decoded = ids.filter_map { |id| Spree::Category.decode_prefixed_id(id) }
          records += Spree::Category.where(id: decoded).to_a if decoded.any?
        end
        return none if records.empty?

        taxon_ids = records.flat_map(&:cached_self_and_descendants_ids).uniq

        joins(:product_categories).where(Spree::ProductCategory.table_name => { category_id: taxon_ids }).distinct
      end

      # Products in a collection (flat — collections have no hierarchy).
      # Accepts a Collection record or a prefixed ID string (e.g. 'coll_xxx').
      def self.in_collection(collection_or_id)
        collection = collection_or_id.is_a?(String) ? Spree::Collection.find_by_prefix_id(collection_or_id) : collection_or_id
        return none unless collection

        joins(:product_collections).where(Spree::ProductCollection.table_name => { collection_id: collection.id }).distinct
      end

      scope :ascend_by_taxons_min_position, ->(taxon_ids) {
        min_position_sql = "MIN(#{Spree::ProductCategory.table_name}.position)"

        joins(:product_categories).
          where(Spree::ProductCategory.table_name => { category_id: taxon_ids }).
          select("#{Product.table_name}.*", "#{min_position_sql} AS min_taxon_position").
          group("#{Product.table_name}.id").
          # Ties fall back to id, so the order holds across queries and pages.
          order(Arel.sql("#{min_position_sql} ASC"), arel_table[:id].asc)
      }

      scope :with_option_value, ->(option, value) {
        option_type_id = case option
                         when OptionType then option.id
                         when Integer then option
                         else
                           if OptionType.column_for_attribute('id').type == :uuid
                             OptionType.where(id: option).or(OptionType.where(name: option))&.first&.id
                           else
                             OptionType.where(name: option)&.first&.id
                           end
                         end

        next Product.group("#{Spree::Product.table_name}.id").none if option_type_id.blank?

        group("#{Spree::Product.table_name}.id").
          joins(variants: :option_values).
          where(Spree::OptionValue.table_name => { name: value, option_type_id: option_type_id })
      }

      # Filters products by option value IDs (prefix IDs like 'optval_xxx').
      # Groups values by option type automatically:
      #   - Within the same option type: OR (Blue OR Red)
      #   - Across different option types: AND ((Blue OR Red) AND (S OR M))
      #
      # The AND must hold *within one variant*: "Blue and XL" means a product
      # that sells a blue XL, not one that happens to sell a blue small beside
      # a red XL. Every axis is therefore counted against the same variant row
      # rather than asked of the product separately — which is also what keeps
      # a filter honest once several sellers list variants on one product.
      #
      # +variants+ narrows which variants may answer: the storefront passes
      # +Variant.for_option_filters+, while the admin keeps every variant.
      def self.with_option_value_ids(*ids, variants: nil)
        ids = ids.flatten.compact
        return none if ids.empty?

        actual_ids = ids.map { |id| id.to_s.include?('_') ? OptionValue.decode_prefixed_id(id) : id }.compact
        return none if actual_ids.empty?

        grouped = OptionValue.where(id: actual_ids).group_by(&:option_type_id)
        return none if grouped.empty?

        matching_product_ids = (variants || Variant).where(deleted_at: nil).
                               joins(option_value_variants: :option_value).
                               where(OptionValue.table_name => { id: actual_ids }).
                               group(Variant.arel_table[:id]).
                               having(OptionValue.arel_table[:option_type_id].count(true).eq(grouped.size)).
                               select(:product_id)

        where(id: matching_product_ids)
      end

      scope :not_deleted, -> {
        where("#{Product.quoted_table_name}.deleted_at IS NULL or #{Product.quoted_table_name}.deleted_at >= ?", Time.zone.now)
      }

      def self.not_discontinued(only_not_discontinued = true)
        return all if only_not_discontinued == '0' || !only_not_discontinued

        channel = Spree::Current.channel
        return where(discontinue_on: [nil, Time.current.beginning_of_minute..]) unless channel

        not_discontinued_on(channel)
      end

      # Published on the channel and not yet unpublished from it — a channel
      # publication's end date is the product's discontinuation there.
      #
      # @param channel [Spree::Channel]
      # @return [ActiveRecord::Relation<Spree::Product>]
      def self.not_discontinued_on(channel)
        for_channel(channel).where(Spree::ProductPublication.table_name => { unpublished_at: [nil, Time.current.beginning_of_minute..] })
      end

      # Products the shop sells in this currency. Base prices only: a price
      # list's rows are what one audience pays under an agreement, so a product
      # priced only by a contract is not on sale here to everyone
      # (docs/plans/6.0-volume-pricing.md).
      def self.with_currency(currency)
        joins(variants: :prices).
          where(Price.table_name => { currency: currency.upcase }).
          merge(Price.listing).
          distinct
      end

      # @param available_on [Time, nil] cutoff for the published_at filter.
      #   When passed, products are only included if their current-channel
      #   publication's +published_at+ is at or before this time. When +nil+,
      #   published_at is not filtered — matches legacy semantics where
      #   +.available+ without args returned future-dated products too.
      # @param currency [String, nil] currency to require a price in; nil
      #   falls back to the default store's default currency.
      # @param include_preorderable [Boolean] when true (storefront), products
      #   scheduled to publish later are still included if they have an active
      #   pre-order variant, so a "coming soon" launch can be pre-ordered before
      #   its publish date. Channel context only.
      def self.available(available_on = nil, currency = nil, include_preorderable: false)
        cutoff = available_on
        cutoff = cutoff.beginning_of_minute if cutoff.respond_to?(:beginning_of_minute)

        scope = not_discontinued.where(status: 'active')

        if cutoff
          scope = if (channel = Spree::Current.channel)
                    pub = Spree::ProductPublication.table_name
                    channel_scope = scope.for_channel(channel)
                    if include_preorderable
                      variants = Spree::Variant.quoted_table_name
                      products = Product.quoted_table_name
                      channel_scope.where(
                        "#{pub}.published_at IS NULL OR #{pub}.published_at <= :cutoff OR " \
                        "EXISTS (SELECT 1 FROM #{variants} WHERE #{variants}.product_id = #{products}.id " \
                        "AND #{variants}.deleted_at IS NULL AND #{variants}.preorderable = :preorderable " \
                        "AND (#{variants}.discontinue_on IS NULL OR #{variants}.discontinue_on > :cutoff) " \
                        "AND (#{variants}.preorder_ships_at IS NULL OR #{variants}.preorder_ships_at > :cutoff))",
                        cutoff: cutoff, preorderable: true
                      )
                    else
                      channel_scope.where(pub => { published_at: [nil, ..cutoff] })
                    end
                  else
                    scope.where(Product.table_name => { available_on: ..cutoff })
                  end
        end

        # Class-level scope, so there is no product to ask — the ambient store
        # decides, and its currency is the fallback when none was passed.
        store = Spree::Current.store
        unless Spree::StorePreferences.read(store, :show_products_without_price)
          currency ||= store&.default_currency
          scope = scope.with_currency(currency)
        end

        scope
      end

      def self.for_channel(channel)
        joins(:product_publications).where(Spree::ProductPublication.table_name => { channel_id: channel.id })
      end

      def self.active(currency = nil)
        available(nil, currency)
      end

      # Orders products by best-selling metrics (+units_sold_count+, +revenue+)
      # tracked directly on +spree_products+. Uses Arel::Nodes::As so that
      # ORDER BY expressions appear in SELECT and work with DISTINCT (same
      # pattern as the price sorting scopes).
      scope :by_best_selling, ->(order_direction = :desc) {
        p_table = Product.table_name
        units_expr = Arel.sql("COALESCE(#{p_table}.units_sold_count, 0)")
        revenue_expr = Arel.sql("COALESCE(#{p_table}.revenue, 0)")

        order_dir = order_direction == :desc ? :desc : :asc

        select("#{p_table}.*").
          select(Arel::Nodes::As.new(units_expr, Arel.sql('best_selling_units'))).
          select(Arel::Nodes::As.new(revenue_expr, Arel.sql('best_selling_revenue'))).
          order(units_expr.send(order_dir)).
          order(revenue_expr.send(order_dir))
      }

      # Orders products by the date they went on sale: their publication date on
      # the current channel, else the legacy +available_on+ column, else when
      # they were created. Publications published immediately carry no date, so
      # sorting on +available_on+ alone left Newest and Oldest in the same order.
      # The id breaks ties so the two directions are exact opposites.
      scope :by_available_on, lambda { |order_direction = :desc|
        products = Product.table_name
        order_dir = order_direction == :asc ? :asc : :desc
        dates = ["#{products}.available_on", "#{products}.created_at"]
        if (channel = Spree::Current.channel)
          publication_date = ProductPublication.where(channel_id: channel.id).
                             where("#{ProductPublication.table_name}.product_id = #{products}.id").
                             select(:published_at)
          dates.unshift("(#{publication_date.to_sql})")
        end
        date_expr = Arel.sql("COALESCE(#{dates.join(', ')})")

        select("#{products}.*").
          select(Arel::Nodes::As.new(date_expr, Arel.sql('available_on_sort'))).
          # By the alias: MySQL never matches a subquery in ORDER BY to the same
          # one in a DISTINCT select list.
          order(Arel.sql("available_on_sort #{order_dir.upcase}")).
          order(arel_table[:id].send(order_dir))
      }

      # Sorts a filtered list, showing each product once. The filters move into
      # a subquery: PostgreSQL refuses to order a DISTINCT list by a column it
      # does not select, and a filter on any variant's SKU lends its table to a
      # sort on the default variant's. A sort that reaches many records per
      # product, such as any variant's SKU, is skipped, as it would repeat
      # products. Ransack joins an association even for an unknown name that
      # starts with it, so the start of the name decides.
      #
      # @param sorts [Array<String>] Ransack sorts, such as `name asc`
      # @param auth_object [Symbol, nil] who is sorting
      # @return [ActiveRecord::Relation]
      def self.sort_filtered(sorts, auth_object: nil)
        products = all
        sorts = sorts.reject do |sort|
          name = sort.split.first.to_s
          path = _ransack_aliases.fetch(name, name)
          next if ransackable_attributes(auth_object).include?(path) || ransack_path_to_one?(path)

          ransackable_associations(auth_object).any? { |association| path.start_with?("#{association}_") }
        end

        products.except(:joins, :left_outer_joins, :where, :references, :select, :order, :distinct).
          where(id: products.reorder(nil).reselect(:id)).
          ransack({ s: sorts }, auth_object: auth_object).result.
          with_translation_fallback_order
      end

      # .search_by_name — simple ILIKE on product name
      def self.search_by_name(query)
        i18n { name.lower.matches("%#{query.downcase}%") }
      end

      def self.price_table_name
        Price.quoted_table_name
      end
      private_class_method :price_table_name

    end
  end
end
