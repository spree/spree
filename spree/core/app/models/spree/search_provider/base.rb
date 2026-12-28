module Spree
  module SearchProvider
    class Base
      # Sort keys a provider accepts beyond the product's sortable
      # attributes. `price` also sorts descending as `-price`.
      SORT_FIELDS = %w[price best_selling manual].freeze
      PRICE_SORTS = %w[price -price].freeze

      # The price sorts are also ransackable scopes, so older callers send them
      # as filters (`q[ascend_by_price]=1`). They are read as the sort.
      FILTER_SORTS = { 'ascend_by_price' => 'price', 'descend_by_price' => '-price' }.freeze

      # The sort a price flag among the filters asks for. Like Ransack, `0`
      # and `false` ask for none; a list is not a flag and asks for none either.
      #
      # @param filters [Hash, ActionController::Parameters, nil]
      # @return [String, nil] `price`, `-price` or nil
      def self.filter_sort(filters)
        return unless filters.respond_to?(:key?)

        FILTER_SORTS.filter_map do |scope, sort|
          flag = filters.key?(scope) ? filters[scope] : filters[scope.to_sym]
          sort if !flag.is_a?(Array) && ActiveModel::Type::Boolean.new.cast(flag)
        end.first
      end

      # The price sort a flag among the filters asks for, when this shopper may
      # sort by price. Nil otherwise, so a caller keeps its own default.
      #
      # @param filters [Hash, ActionController::Parameters, nil]
      # @return [String, nil]
      def filter_sort(filters)
        self.class.filter_sort(filters) unless prices_hidden?
      end

      attr_reader :store, :audience

      # The customer searching, or nil for a guest. The Store API assigns it,
      # so a provider that counts in its own index can keep those counts to
      # the catalogs this buyer sees ({#narrowing_catalogs}).
      # @return [Object, nil]
      attr_accessor :customer

      # Whether this provider requires background indexing jobs.
      # Override in subclasses. Database provider returns false.
      def self.indexing_required?
        false
      end

      # @param store [Spree::Store]
      # @param audience [Symbol, Object, nil] who searches: `:store` (shoppers)
      #   limits filters and sorts to what the storefront may see; `nil` is the
      #   back office, and an object is a back-office caller with limited
      #   permissions (see Spree::RansackableAttributes)
      def initialize(store, audience: :store)
        @store = store
        @audience = audience
      end

      # @return [CustomFieldSchema]
      def custom_field_schema
        @custom_field_schema ||= CustomFieldSchema.new(store, audience: audience)
      end

      # Deprecated 6.0 name, removed in 6.3.
      def metafield_schema
        Spree::Deprecation.warn('#metafield_schema is deprecated and will be removed in Spree 6.3. Use #custom_field_schema instead.')
        custom_field_schema
      end

      # Search and paginate products. Does NOT compute filter facets — use #filters for that.
      #
      # @param scope [ActiveRecord::Relation] base scope (store-scoped, visibility-filtered, authorized)
      # @param query [String, nil] text search query
      # @param filters [Hash] structured filters (price_gte, with_option_value_ids, in_category, in_categories, etc.)
      # @param sort [String, nil] sort param (e.g. 'price', '-price', 'best_selling')
      # @param page [Integer] page number
      # @param limit [Integer] results per page
      # @return [SearchResult]
      def search_and_filter(scope:, query: nil, filters: {}, sort: nil, page: 1, limit: 25)
        raise NotImplementedError
      end

      # Compute filter facets, sort options, and total count for the given scope.
      # Called by the dedicated filters endpoint — kept separate from search_and_filter
      # to avoid expensive facet queries on every product listing.
      #
      # @param scope [ActiveRecord::Relation] base scope
      # @param query [String, nil] text search query
      # @param filters [Hash] structured filters
      # @return [FiltersResult]
      def filters(scope:, query: nil, filters: {})
        raise NotImplementedError
      end

      # Index a product — called after product save. No-op for database provider.
      #
      # @param product [Spree::Product] the product to index
      def index(product)
        # no-op by default
      end

      # Remove a product from the index.
      #
      # @param product [Spree::Product] the product to remove
      def remove(product)
        # no-op by default
      end

      # Remove a document from the index by prefixed ID (used when record is already deleted).
      #
      # @param prefixed_id [String] the prefixed ID (e.g. 'prod_abc')
      def remove_by_id(prefixed_id)
        # no-op by default
      end

      # Index a batch of documents. Called by rake task with pre-serialized documents.
      #
      # @param documents [Array<Hash>] serialized product documents
      def index_batch(documents)
        # no-op by default
      end

      # Configure index settings (filterable, sortable, searchable attributes).
      # Called by rake task before indexing. No-op for database provider.
      def ensure_index_settings!
        # no-op by default
      end

      # Bulk reindex — full catalog sync. Called manually or via rake task.
      #
      # @param scope [ActiveRecord::Relation] products to reindex (default: all in store)
      def reindex(scope = nil)
        # no-op by default
      end

      private

      # Whether a shopper who may not see prices is searching
      # ({Spree::Current#prices_hidden}). Price filters and sorts are then
      # ignored, as the Product model ignores them in Ransack.
      def prices_hidden?
        audience == :store && Spree::Current.prices_hidden.present?
      end

      # The catalogs that narrow what the buyer sees, resolved as the product
      # listing resolves them. Empty for the back office and for a buyer who
      # sees the whole channel range.
      #
      # @return [Array<Spree::Catalog>]
      def narrowing_catalogs
        return [] unless audience == :store

        Spree::Catalog.narrowing(Spree::Catalog.for_buyer(store: store, customer: customer, channel: Spree::Current.channel))
      end

      def locale
        Spree::Current.locale || store.default_market&.default_locale || I18n.locale.to_s
      end

      def currency
        Spree::Current.currency || store.default_market&.currency
      end

      def in_stock_filter?(filters)
        ActiveModel::Type::Boolean.new.cast(filters['in_stock'] || filters[:in_stock]) == true
      end

      def option_filter_variants(filters)
        return unless audience == :store

        Spree::Variant.for_option_filters(currency, in_stock: in_stock_filter?(filters), store: store)
      end
    end
  end
end
