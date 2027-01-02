module Spree
  module Reporting
    # Every association path a joins spec reaches, in ActiveRecord's joins
    # format: `[{ variant: { product: :product_categories } }]` reaches
    # [:variant], [:variant, :product] and [:variant, :product, :product_categories].
    # Comparing paths rather than top-level names keeps a nested join from
    # passing for its first hop alone.
    #
    # @param joins [Symbol, String, Hash, Array, nil]
    # @return [Array<Array<Symbol>>]
    def self.join_paths(joins, prefix = [])
      case joins
      when Hash
        joins.flat_map { |name, nested| [prefix + [name.to_sym]] + join_paths(nested, prefix + [name.to_sym]) }
      when Array then joins.flat_map { |join| join_paths(join, prefix) }
      when Symbol, String then [prefix + [joins.to_sym]]
      else []
      end.uniq
    end

    # Whether the joins carried cover every association path the required
    # joins reach.
    def self.joins_cover?(carried, required)
      (join_paths(required) - join_paths(carried)).empty?
    end

    # A metric aggregates rows into one number.
    #
    # @!attribute sql
    #   Portable aggregate SQL fragment (no DB-specific functions).
    # @!attribute base
    #   Root relation the aggregate runs against (:orders or :line_items).
    # @!attribute format
    #   :money | :integer | :decimal | :percent — :money metrics force a
    #   single-currency scope; :percent metrics arrive as the number a merchant
    #   reads (42.5), not the fraction.
    # @!attribute ratio
    #   Derived metrics: [numerator_metric, denominator_metric], computed
    #   post-aggregation per row and for totals.
    # @!attribute subject
    #   Callable returning the model class a caller must be able to read for
    #   this number — for a metric that exposes money outside the order itself,
    #   like the marketplace's commission. Declared with key_scope.
    # @!attribute key_scope
    #   API-key scope the same number requires.
    # @!attribute requires_grouping
    #   Dimension name this metric is only meaningful grouped by (e.g.
    #   :customer for a lifetime figure). Ungrouped it is refused, and it
    #   publishes no dimensionless total.
    # @!attribute grouped_sql
    #   Optional aggregate used only for the grouped query, where dimension
    #   joins are present. See #sql_for.
    # @!attribute grouped_joins
    #   The dimension joins grouped_sql reads from. The grouped query carries
    #   only the joins of the dimensions it groups by, so grouped_sql applies
    #   only when one of them brought these in; any other grouping falls back
    #   to `sql`. Required with grouped_sql. A `sql` that reads the same rows
    #   through a subquery may embed `%{dimension_filters}`, which receives the
    #   filters on dimensions joining those rows as extra AND conditions.
    # @!attribute suggests
    #   Metric to reach for instead when this one is refused for a breakdown
    #   it cannot answer — named in the error so a caller learns the
    #   vocabulary from the refusal rather than by trial.
    Metric = Struct.new(:name, :sql, :base, :format, :ratio, :subject, :key_scope,
                        :requires_grouping, :suggests, :grouped_sql, :grouped_joins, keyword_init: true) do
      # The aggregate to use when the query carries its dimension joins. A
      # metric whose money lives on a joined row reads it directly there, and
      # falls back to `sql` when that row is not joined: for the dimensionless
      # total, which has no joins, and for a breakdown by a dimension that does
      # not join it (promotion discounts by seller), where the joined table is
      # not in the FROM clause at all.
      #
      # @param grouped [Boolean] whether this is the grouped query
      # @param joins [Array<Symbol, Hash>] the joins the grouped query carries,
      #   in ActiveRecord's joins format
      # @return [String]
      def sql_for(grouped:, joins: [])
        return sql unless grouped && grouped_sql.present? && grouped_joins.present?

        Reporting.joins_cover?(joins, grouped_joins) ? grouped_sql : sql
      end

      def derived? = ratio.present?

      # The dimension this metric only means anything inside of. A customer's
      # lifetime value is not a figure the whole store has, so a query that
      # does not group by that dimension is refused and the dimensionless
      # total is suppressed rather than rendered as a headline.
      def per_group? = requires_grouping.present?
      def money? = format == :money

      # A value as the API and exports write it: money to the currency's
      # decimal places, other decimals without trailing zeros, counts as
      # integers.
      #
      # @param value [Numeric, nil]
      # @param currency [String, nil]
      # @return [String, Integer, nil]
      def format_value(value, currency)
        return value if value.nil? || format == :integer

        money? ? Spree::Money::Rounding.format(value, currency) : Spree::Money::Rounding.format_decimal(value)
      end
    end

    # A dimension groups rows. The definition owns every behavior keyed off
    # it, so an extension-registered dimension works end-to-end (filtering,
    # hydration, authorization) without touching core.
    #
    # @!attribute base
    #   The finest base able to express this grouping (:orders groupings are
    #   also reachable from :line_items via the order join; not vice versa).
    # @!attribute column
    #   Group-by column (symbol on the base table, or a table-qualified string).
    # @!attribute expression
    #   SQL computing the key instead of a column (a String, or a lambda
    #   returning one so model constants load lazily).
    # @!attribute joins
    #   Extra association joins the grouping needs (from the base relation).
    # @!attribute type
    #   :value | :time — :time dimensions take a grain and zero-fill buckets.
    # @!attribute lookup
    #   Schema tag naming what the dimension's keys identify (e.g. :product) —
    #   set alongside +hydrate+ so clients know display payloads are coming.
    # @!attribute resolve
    #   ->(store, value) resolving filter values (prefixed ids) to raw keys,
    #   always through store-scoped collections. Omitted = values pass through.
    # @!attribute hydrate
    #   ->(store, keys, params) returning { raw_key => { id:, label:, meta: } }
    #   display payloads for the API layer. Omitted = raw keys on the wire.
    # @!attribute subject
    #   -> { SomeClass } authorization subject. JWT admin sessions must be
    #   able to `:read` the class to reference the member; order data itself
    #   is covered by the base Spree::Order check. Lazy so registration never
    #   autoloads models.
    # @!attribute key_scope
    #   API-key scope (e.g. 'read_products') required alongside `read_reports`
    #   for secret keys to reference the member. Mandatory whenever `subject`
    #   is declared, so key access is decided at registration, never skipped.
    # @!attribute values
    #   Enumerable raw values for status-like dimensions (an Array, or a lambda
    #   returning one so model constants load lazily). Published in the schema
    #   as the filter value list.
    # @!attribute population
    #   Lambda (store) -> relation enumerating every record the dimension can
    #   group by. Declared rather than inferred from `lookup`, because it is
    #   what `include_empty` reads to produce rows for members with no
    #   matching facts ("which products never sold"); a dimension without one
    #   refuses `include_empty` instead of quietly returning only what sold.
    Dimension = Struct.new(:name, :base, :column, :expression, :joins, :type, :grains, :lookup,
                           :resolve, :hydrate, :subject, :key_scope, :values, :population, keyword_init: true) do
      def time? = type == :time

      def population? = population.present?

      # A dimension whose key is computed rather than read from a column. The
      # compiler validates `column` down to `table.column` so registration
      # cannot smuggle SQL by accident; `expression` is how a developer says
      # the SQL is deliberate, and it carries the same trust as a metric's.
      def expression? = expression.present?

      def expression_sql
        expression.respond_to?(:call) ? expression.call : expression
      end

      def enumerated_values
        values.respond_to?(:call) ? values.call : values
      end
    end

    # A relation metrics aggregate over, and the family it belongs to.
    #
    # Bases exist because the things a store measures sit at different grains:
    # an order has no payment method, a payment has no line items, a stock
    # movement has neither a customer nor a currency. A base names one grain,
    # says how to reach it store-scoped, and declares which family it can be
    # queried alongside.
    #
    # @!attribute family
    #   Bases sharing a family combine in one query (:orders and :line_items
    #   both answer questions about sales). Bases in different families never
    #   do — the query refuses the mix rather than inventing a join between
    #   grains that have no honest relationship.
    # @!attribute relation
    #   ->(store, range, currency) returning the store-scoped, range-filtered
    #   relation. Money bases filter the currency; countable ones ignore it.
    # @!attribute table
    #   The base's own table, as a %{placeholder}. Where a bare `column:`
    #   symbol on one of its dimensions is read from. Deliberately separate
    #   from time_column: a line item's clock lives on its order.
    # @!attribute time_column
    #   Table-qualified column the range filters on, named in the schema so a
    #   caller knows what "last 30 days" means for this base.
    # @!attribute reaches
    #   Bases whose dimensions this one can group by, itself included. An
    #   :orders dimension is reachable from :line_items through the order join;
    #   not the reverse.
    # @!attribute clock
    #   What this base's time column means, in a merchant's words ("anchored
    #   on when the order completed"). Named in the cross-family refusal so a
    #   caller can see why two metrics cannot share a row.
    # @!attribute seller_column
    #   Table-qualified column naming the seller a row belongs to. A query run
    #   for one seller is refused on a base that declares none.
    Base = Struct.new(:name, :family, :table, :relation, :time_column, :reaches, :clock, :seller_column, keyword_init: true) do
      def reaches?(dimension_base) = reaches.key?(dimension_base)

      # The association a dimension on `dimension_base` is joined through from
      # here — nil when it is this base's own, so the join needs no hop.
      def path_to(dimension_base) = reaches[dimension_base]
    end

    # A point-in-time count of things that need attention right now: orders
    # waiting to ship, returns waiting on a decision, variants running low.
    # No time range, no currency and no base — a counter is not a report
    # over a period but the state of the store at this instant, which is why
    # it is evaluated by a lambda rather than compiled into the query.
    #
    # @!attribute count
    #   ->(store, channel:) returning an Integer. A channel narrows what can
    #   be narrowed (orders); store-wide facts such as stock ignore it.
    # @!attribute subject / key_scope
    #   Authorization, declared the same way as on metrics and dimensions,
    #   so a caller sees only the counters over data they may read.
    # @!attribute link
    #   Where the number leads, declared beside the count so the two cannot
    #   disagree: `{ resource: 'orders', filters: [{ field:, operator:, value: }] }`.
    #   Omitted when no list can honestly show exactly what was counted.
    # @!attribute nav
    #   Key of the sidebar entry this count badges, when it badges one. The
    #   dashboard reads it rather than mapping counter names to nav entries
    #   itself, so an extension's counter can badge its own nav entry without
    #   a dashboard release.
    # @!attribute seller_count
    #   ->(seller) returning the same count over one seller's own records.
    #   A counter that declares none is never shown to a seller, and one that
    #   declares only this is never shown to staff.
    Counter = Data.define(:name, :count, :subject, :key_scope, :link, :nav, :seller_count)

    # Allowlist of queryable metrics, dimensions and counters. One global
    # instance lives at `Spree.reporting`; core seeds the starter vocabulary in
    # the engine initializer and applications/extensions append theirs in
    # initializer files.
    class Registry
      attr_reader :metrics, :dimensions, :bases, :counters

      def initialize
        @metrics = {}
        @dimensions = {}
        @bases = {}
        @counters = {}
      end

      # @param name [Symbol]
      # @param family [Symbol] bases sharing a family combine in one query
      # @param table [String] the base's own table as a %{placeholder}
      # @param relation [Proc] ->(store, range, currency) → store-scoped relation
      # @param time_column [String] table-qualified column the range filters on
      # @param reaches [Array<Symbol>] bases whose dimensions this one can group by
      # @param reaches [Hash, Array, nil] bases whose dimensions this one can
      #   group by, mapped to the association they are reached through (nil for
      #   its own). An Array is read as "reachable, on this base's own table".
      def base(name, family:, table:, relation:, time_column:, replace: false, reaches: nil, clock: nil, seller_column: nil)
        name = name.to_sym
        raise ArgumentError, "base #{name} already registered (pass replace: true to override)" if @bases.key?(name) && !replace

        @bases[name] = Base.new(name: name, family: family, table: table, relation: relation,
                                time_column: time_column, reaches: normalize_reaches(name, reaches),
                                clock: clock, seller_column: seller_column)
      end

      def normalize_reaches(name, reaches)
        return { name => nil } if reaches.nil?
        return reaches.to_h { |base_name| [base_name, nil] } if reaches.is_a?(Array)

        reaches
      end

      def base!(name)
        @bases[name.to_sym] || raise(UnknownMember.new(:base, name, @bases.keys))
      end

      def metric(name, replace: false, **opts)
        name = name.to_sym
        raise ArgumentError, "metric #{name} already registered (pass replace: true to override)" if @metrics.key?(name) && !replace
        if opts[:subject] && opts[:key_scope].blank?
          raise ArgumentError, "metric #{name} declares a subject and must also declare its key_scope"
        end

        if opts[:grouped_sql].present? && opts[:grouped_joins].blank?
          raise ArgumentError, "metric #{name} declares grouped_sql and must also declare the grouped_joins it reads"
        end

        opts[:format] ||= :integer
        @metrics[name] = Metric.new(name: name, **opts)
      end

      def dimension(name, replace: false, **opts)
        name = name.to_sym
        raise ArgumentError, "dimension #{name} already registered (pass replace: true to override)" if @dimensions.key?(name) && !replace
        if opts[:subject] && opts[:key_scope].blank?
          raise ArgumentError, "dimension #{name} declares a subject and must also declare its key_scope"
        end

        if opts[:column].blank? && opts[:expression].blank?
          raise ArgumentError, "dimension #{name} needs a column or an expression"
        end

        if opts[:population] && !opts[:population].respond_to?(:call)
          raise ArgumentError, "dimension #{name} needs a callable population"
        end

        opts[:type] ||= :value
        @dimensions[name] = Dimension.new(name: name, **opts)
      end

      # @param name [Symbol]
      # @param count [Proc] ->(store, channel:) → Integer
      # @param seller_count [Proc, nil] ->(seller) → Integer
      # @param link [Hash, nil] `{ resource:, filters: [{ field:, operator:, value: }] }`
      # @param nav [String, nil] sidebar entry key this count badges
      def counter(name, replace: false, count: nil, seller_count: nil, subject: nil, key_scope: nil, link: nil, nav: nil)
        name = name.to_sym
        raise ArgumentError, "counter #{name} already registered (pass replace: true to override)" if @counters.key?(name) && !replace
        raise ArgumentError, "counter #{name} declares a subject and must also declare its key_scope" if subject && key_scope.blank?

        counts = [count, seller_count].compact
        raise ArgumentError, "counter #{name} needs a callable count" if counts.empty? || !counts.all? { |counting| counting.respond_to?(:call) }

        @counters[name] = Counter.new(name: name, count: count, subject: subject, key_scope: key_scope,
                                      link: link, nav: nav, seller_count: seller_count)
      end

      def metric!(name)
        @metrics[name.to_sym] || raise(UnknownMember.new(:metric, name, @metrics.keys))
      end

      def counter!(name)
        @counters[name.to_sym] || raise(UnknownMember.new(:counter, name, @counters.keys))
      end

      def dimension!(name)
        @dimensions[name.to_sym] || raise(UnknownMember.new(:dimension, name, @dimensions.keys))
      end

      # Whether a metric can be grouped or filtered by a dimension: every
      # aggregated component of the metric must sit on a base that reaches the
      # dimension's base. Order totals per product would double count, so
      # :orders does not reach :line_items; the reverse holds through the order
      # join. The single rule the schema and the compiler share.
      #
      # @param metric [Metric]
      # @param dimension [Dimension]
      # @return [Boolean]
      def compatible?(metric, dimension)
        components(metric).all? { |component| base!(component.base).reaches?(dimension.base) }
      end

      # A derived metric aggregates nothing itself — its components do.
      def components(metric)
        metric.derived? ? metric.ratio.map { |name| metric!(name) } : [metric]
      end

      # The family a metric belongs to, read through its components so a
      # derived metric answers with its ingredients' family rather than nil.
      def family_of(metric)
        base!(components(metric).first.base).family
      end
    end
  end
end
