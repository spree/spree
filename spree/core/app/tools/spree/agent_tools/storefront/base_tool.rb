module Spree
  module AgentTools
    module Storefront
      # What every storefront tool shares: the surface it belongs to, and how
      # it reaches the Store API.
      #
      # A storefront tool reads what the Store API returns for the caller's
      # publishable key and nothing else. It dispatches to the endpoint a
      # storefront would call, so channel visibility, market availability,
      # hidden prices and the publishable key's store all apply exactly as
      # they do there, and the payload is the Store serializer's own.
      class BaseTool < Spree::AgentTool
        DEFAULT_LIMIT = 10
        # The Store API's own page ceiling.
        MAX_LIMIT = 100
        # Far past any catalog an agent pages through, and short of a page
        # number whose offset overflows the database's integer.
        MAX_PAGE = 10_000
        UNREADABLE_ARGUMENTS = 'The store could not read these arguments. Check filters and sort against ' \
                               'this tool\'s description and try again.'.freeze

        audience :store
        # Nothing a publishable key reaches is gated per permission: the key
        # is public, and the Store API decides what it may see.
        permission nil

        class << self
          # The arguments the Store API reads to price and translate a
          # response. A shopper asks in their own currency and language.
          #
          # @return [void]
          def localized_params
            param :currency, description: 'ISO 4217 code to show prices in, e.g. "EUR". Must be one list_markets names.'
            param :locale, description: 'Language to answer in, e.g. "de". Must be one list_markets names.'
            param :country, description: 'ISO 3166-1 alpha-2 code of the shopper\'s country, e.g. "DE". ' \
                                         'Selects the market that sells there, with its currency, language and assortment.'
          end

          # @param default_limit [Integer] the page size when no limit is given
          # @return [void]
          def page_params(default_limit: DEFAULT_LIMIT)
            param :limit, type: :integer,
                          description: "Records per page (default #{default_limit}, at most #{MAX_LIMIT}). " \
                                       'When total exceeds count, pass next_page as page to fetch the rest.'
            param :page, type: :integer, description: "Page number, starting at 1 (default 1, at most #{MAX_PAGE})"
          end

          # @param example [String] what the resource can expand, for the description
          # @return [void]
          def expand_param(example)
            param :expand, type: :array, items: :string,
                           description: "Related records to include, e.g. #{example}"
          end
        end

        protected

        # A page of records, with what the endpoint counted.
        #
        # @param resource [String] a {StoreResourceMap} key
        # @param query [Hash] query parameters, blank values dropped
        # @return [Hash]
        def list(resource, query = {}, **segments)
          response = get(resource, :index, query.merge(limit: capped_limit(query[:limit]), page: query[:page].to_i.clamp(1, MAX_PAGE)),
                         **segments)
          return refusal(response) unless response.success?

          meta = response.meta || {}
          records = Array(response.data)
          {
            # The count the store holds, not the size of this page, which a
            # model would otherwise report as the answer.
            total: meta['count'] || records.size,
            count: records.size,
            page: meta['page'],
            pages: meta['pages'],
            next_page: meta['next'],
            records: records
          }.compact
        end

        # One record, or the whole of a response that is not a list.
        #
        # @param resource [String]
        # @param action [Symbol]
        # @param query [Hash]
        # @return [Hash]
        def fetch(resource, action = :show, query = {}, **segments)
          response = get(resource, action, query, **segments)
          return refusal(response) unless response.success?

          response.data.to_h
        end

        # Each product with `storefront_url`, the address of its page on the
        # storefront, built as the Google Merchant Center feed builds it, so
        # an agent can hand the shopper a link.
        #
        # The slug is the one in the store's default locale, read from the
        # products table rather than taken from the result: the Store API finds
        # a product by its default-locale slug whatever the locale, but by a
        # translated slug only in that slug's own locale, and the path names
        # no locale.
        #
        # @param products [Array<Hash>] Store API product records
        # @return [Array<Hash>]
        def with_storefront_urls(products)
          ids = products.to_h { |product| [product['id'], Spree::Product.decode_prefixed_id(product['id'])] }
          slugs = Spree::Product.where(id: ids.values.compact).pluck(:id, :slug).to_h
          origin = context.store.storefront_url

          products.map do |product|
            slug = slugs[ids[product['id']]]
            slug ? product.merge('storefront_url' => "#{origin}/products/#{slug}") : product
          end
        end

        # The arguments the Store API reads as they are, with lists joined the
        # way it expects them.
        #
        # @return [Hash]
        def query_from(**arguments)
          arguments.each_with_object({}) do |(name, value), query|
            next if value.nil? || value == '' || value == []

            query[name] = value.is_a?(Array) ? value.join(',') : value
          end
        end

        # Store API product filters with the tool's own arguments laid over
        # them. An argument given wins over the same key in `filters`; one left
        # out keeps whatever `filters` said. Keys are strings either way.
        #
        # @param filters [Hash, nil]
        # @param arguments [Hash] `search:`, `in_category:`…
        # @return [Hash]
        def search_filters(filters, **arguments)
          filters_from(filters).transform_keys(&:to_s).merge(arguments.transform_keys(&:to_s).compact_blank)
        end

        # Store API filters, as the model sent them. Anything but an object
        # is the schema filled in wrongly, which the adapter reports to the
        # model as a tool error.
        #
        # @return [Hash]
        def filters_from(filters)
          return {} if filters.blank?
          raise ArgumentError, 'filters must be an object, e.g. {"price_gte": "20"}' unless filters.is_a?(Hash)

          filters
        end

        private

        def get(resource, action, query, **segments)
          path = StoreResourceMap.fetch(resource).path_for(action, **segments)
          return missing_segment if path.nil?

          ApiDispatch.new(context).call(method: :get, path: path, params: query)
        end

        def missing_segment
          ApiDispatch::Response.new(status: 400, body: { 'error' => { 'message' => 'Pass the id to look up.' } }, headers: {})
        end

        # The Store API's own message, except for an argument it could not
        # read: that one is a Ruby exception's text ("wrong number of
        # arguments"), which tells a model nothing it can act on.
        def refusal(response)
          error = response.body.is_a?(Hash) ? response.body['error'] : nil
          return { error: UNREADABLE_ARGUMENTS } if error.is_a?(Hash) && error['code'] == 'invalid_request'

          { error: response.error_message }
        end

        def capped_limit(limit)
          return DEFAULT_LIMIT if limit.blank?

          limit.to_i.clamp(1, MAX_LIMIT)
        end
      end
    end
  end
end
