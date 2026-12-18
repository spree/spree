module Spree
  module AgentTools
    module Shopping
      # The base of every Universal Commerce Protocol tool a shopper's agent
      # calls through `POST /api/v3/store/mcp`.
      #
      # Each one reaches the Store API with the caller's publishable key, in
      # the channel the endpoint resolved, so storefront gating, hidden
      # prices and channel scoping apply to an agent as they do to the
      # storefront. No tool reads a model, and nothing here depends on MCP:
      # UCP's REST binding will call the same classes.
      #
      # See docs/plans/6.2-store-mcp-and-ucp.md.
      class Tool < Spree::AgentTool
        audience :store
        # Nothing a publishable key reaches is gated per permission: the key
        # is public, and the Store API decides what it may see.
        permission nil

        # What a product needs for an agent to choose and buy a variant of it.
        PRODUCT_EXPANSIONS = 'variants,default_variant,option_types,option_values,categories'.freeze

        # A country code or name, a language tag: anything longer is not one.
        CONTEXT_VALUE_LIMIT = 64

        META_SCHEMA = {
          'type' => 'object',
          'description' => 'UCP request metadata: {"ucp-agent": {"profile": "<your profile URL>"}}.',
          'properties' => {
            'ucp-agent' => {
              'type' => 'object',
              'properties' => { 'profile' => { 'type' => 'string', 'format' => 'uri' } }
            }
          }
        }.freeze

        CONTEXT_SCHEMA = {
          'type' => 'object',
          'description' => 'Where and for whom the shopper is buying. address_country (ISO 3166-1 alpha-2) picks ' \
                           'the market, with its prices and assortment; language (e.g. "de") the language. ' \
                           'currency is used when that market sells in it; otherwise the market\'s own currency is.',
          'properties' => {
            'address_country' => { 'type' => 'string' },
            'address_region' => { 'type' => 'string' },
            'postal_code' => { 'type' => 'string' },
            'language' => { 'type' => 'string' },
            'currency' => { 'type' => 'string' },
            'intent' => { 'type' => 'string' }
          }
        }.freeze

        # Accepted as the specification describes them and not used yet.
        SIGNALS_SCHEMA = {
          'type' => 'object',
          'description' => 'Signals about the buyer from the agent platform, keyed by reverse-domain name.'
        }.freeze

        # The UCP capability this tool answers for, a key of {Ucp::CAPABILITIES}.
        class_attribute :capability, instance_writer: false

        class << self
          # The tool's `catalog` argument, as the specification nests it.
          #
          # @param properties [Hash] JSON Schema properties beside `context`
          # @param required [Array<String>]
          # @return [void]
          def catalog_schema(description, properties, required: [])
            @catalog_schema = {
              'type' => 'object',
              'description' => description,
              'properties' => properties.merge('context' => CONTEXT_SCHEMA, 'signals' => SIGNALS_SCHEMA),
              'required' => required
            }
          end

          # Every UCP tool takes `meta` and `catalog`.
          #
          # @return [Hash]
          def input_schema
            {
              'type' => 'object',
              'properties' => { 'meta' => META_SCHEMA, 'catalog' => @catalog_schema },
              'required' => ['catalog']
            }
          end
        end

        # @return [ActiveSupport::HashWithIndifferentAccess, nil] the request's
        #   UCP metadata, such as the agent's profile address
        attr_reader :meta

        # @param catalog [Hash] the operation's parameters, as UCP nests them
        # @param meta [Hash, nil] UCP request metadata
        # @return [Hash] a UCP response
        def call(catalog:, meta: nil)
          @meta = object(meta)
          catalog = object(catalog)
          return invalid_argument(:catalog) if catalog.nil?

          answer(catalog)
        end

        # A UCP error is answered as a normal result, and recorded as refused.
        def refused?(result)
          result.is_a?(Hash) && result.dig(:ucp, :status) == 'error'
        end

        protected

        # @param catalog [ActiveSupport::HashWithIndifferentAccess]
        # @return [Hash]
        def answer(catalog)
          raise NotImplementedError
        end

        # A Store API read, through a path {StoreResourceMap} lists.
        #
        # @param resource [String] a {StoreResourceMap} key
        # @param action [Symbol]
        # @param params [Hash] query parameters
        # @param segments [Hash] path segments, such as `id:`
        # @return [ApiDispatch::Response]
        def store_api(resource, action, params: {}, **segments)
          path = StoreResourceMap.fetch(resource).path_for(action, **segments)
          return ApiDispatch::Response.new(status: 404, body: nil, headers: {}) if path.nil?

          ApiDispatch.new(context).call(method: :get, path: path, params: params)
        end

        # The Store API parameters a UCP `context` stands for. The country
        # picks the market, and the market decides the currency: a currency
        # the agent asks for is used only when that market sells in it, which
        # is exactly when it is the market's own. So it is not sent, and the
        # answer is always in the market's currency, as the specification
        # lets the store decide.
        #
        # @param catalog [Hash] the tool's `catalog` argument
        # @return [Hash] `country:` and `locale:`, when given
        def localization(catalog)
          given = object(catalog[:context]) || {}

          {
            country: context_value(given[:address_country]),
            locale: context_value(given[:language])
          }.compact
        end

        # The currency the market for this `context` sells in, read from the
        # Store API. Only a price filter needs it, to read amounts the agent
        # sent in minor units.
        #
        # @param catalog [Hash]
        # @return [String, Hash] the currency code, or a UCP error
        def market_currency(catalog)
          response = store_api('markets', :index, params: localization(catalog).slice(:locale))
          return failure(response) unless response.success?

          markets = Array(response.data)
          country = localization(catalog)[:country].to_s.upcase
          market = markets.find { |candidate| Array(candidate['country_codes']).include?(country) } ||
                   markets.find { |candidate| candidate['default'] }
          market&.dig('currency') ||
            Ucp.error('unsupported', 'The store sells in no market, so prices cannot be filtered.', capability)
        end

        # A tool argument as a hash, or nil when the agent sent something
        # else. A string where the specification wants an object is a common
        # slip, and it comes back as a message naming the fix.
        #
        # @param value [Object]
        # @return [ActiveSupport::HashWithIndifferentAccess, nil]
        def object(value)
          value = value.to_unsafe_h if value.respond_to?(:to_unsafe_h)
          value.with_indifferent_access if value.is_a?(Hash)
        end

        # @return [Hash]
        def invalid_argument(name, path: "$.#{name}")
          Ucp.error('invalid', "#{name} must be an object, as this tool's input schema describes.", capability,
                    severity: 'recoverable', path: path)
        end

        # The Store API's own refusal, in its own words. A missing record is
        # `not_found`. Anything else the agent may correct and retry.
        #
        # @param response [ApiDispatch::Response]
        # @return [Hash]
        def failure(response)
          return Ucp.error('not_found', 'Nothing with this id is for sale here.', capability) if response.status == 404

          error = response.body.is_a?(Hash) ? response.body['error'] : nil
          code = error.is_a?(Hash) ? error['code'].presence : nil
          Ucp.error(code || 'invalid', response.error_message.to_s, capability, severity: 'recoverable')
        end

        private

        def context_value(value)
          value.to_s.strip.presence if value.is_a?(String) && value.length <= CONTEXT_VALUE_LIMIT
        end
      end
    end
  end
end
