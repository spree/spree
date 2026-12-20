module Spree
  module AgentTools
    module Shopping
      # Store API records reshaped into Universal Commerce Protocol objects.
      #
      # Only reshaping: every value comes from a Store API response, so what a
      # shopper's agent sees is what the storefront would show. The same
      # prices, the same gating, nothing a Store serializer withholds.
      #
      # UCP amounts are integers in the currency's minor units. The Store
      # API's are canonical decimal strings, converted here and nowhere else.
      #
      # See https://ucp.dev/2026-08-25/specification/overview/ and
      # docs/plans/6.2-store-mcp-and-ucp.md.
      module Ucp
        VERSION = '2026-08-25'.freeze
        SPEC = "https://ucp.dev/#{VERSION}".freeze

        # Each capability's name, where it is specified, and the schema its
        # objects follow.
        CAPABILITIES = {
          catalog_search: { name: 'dev.ucp.shopping.catalog.search',
                            spec: 'shopping/catalog/search', schema: 'shopping/catalog_search.json' },
          catalog_lookup: { name: 'dev.ucp.shopping.catalog.lookup',
                            spec: 'shopping/catalog/lookup', schema: 'shopping/catalog_lookup.json' }
        }.freeze

        class << self
          # The `ucp` block every response carries. It names only the
          # capability the operation belongs to.
          #
          # @param capability [Symbol] a key of {CAPABILITIES}
          # @param status [String] `success` or `error`
          # @return [Hash]
          def envelope(capability, status: 'success')
            { version: VERSION, status: status, capabilities: { CAPABILITIES.fetch(capability)[:name] => [{ version: VERSION }] } }
          end

          # A refusal the agent reads and acts on. UCP answers these as a
          # normal result, not a protocol error, so the agent sees the reason.
          #
          # @param code [String] e.g. `not_found`
          # @param content [String] what happened, and what to do about it
          # @param capability [Symbol]
          # @param severity [String] `recoverable`, `requires_buyer_input`,
          #   `requires_buyer_review` or `unrecoverable`
          # @param path [String, nil] JSONPath of the argument at fault
          # @return [Hash]
          def error(code, content, capability, severity: 'unrecoverable', path: nil)
            {
              ucp: envelope(capability, status: 'error'),
              messages: [{ type: 'error', code: code, content: content, severity: severity, path: path }.compact]
            }
          end

          # The store's business profile, which the storefront serves at
          # `/.well-known/ucp`. It lists the capabilities built so far. No
          # payment handler is offered yet.
          #
          # @param endpoint [String] the MCP endpoint's absolute URL
          # @return [Hash]
          def profile(endpoint:)
            {
              ucp: {
                version: VERSION,
                services: {
                  'dev.ucp.shopping' => [{
                    version: VERSION,
                    spec: "#{SPEC}/specification/overview/",
                    transport: 'mcp',
                    endpoint: endpoint,
                    schema: "#{SPEC}/services/shopping/mcp.openrpc.json"
                  }]
                },
                capabilities: CAPABILITIES.values.to_h do |capability|
                  [capability[:name], [{ version: VERSION, spec: "#{SPEC}/specification/#{capability[:spec]}",
                                         schema: "#{SPEC}/schemas/#{capability[:schema]}" }]]
                end,
                payment_handlers: {}
              }
            }
          end

          # @param json [Hash] a Store API product, with its variants,
          #   default variant, option types and categories expanded
          # @param variants [Array<Hash>, nil] the UCP variants to list, when
          #   the caller narrowed or ordered them; every purchasable one otherwise
          # @return [Hash]
          def product(json, variants: nil)
            variants ||= variants(json)
            prices = variants.filter_map { |variant| variant[:price] }
            list_prices = variants.filter_map { |variant| variant[:list_price] }

            {
              id: json['id'],
              handle: json['slug'],
              title: json['name'],
              description: description(json['description'], json['description_html']),
              url: json['storefront_url'].presence,
              # The id, which `filters.categories` takes back.
              categories: Array(json['categories']).map { |category| { value: category['id'] } }.presence,
              price_range: range(prices),
              list_price_range: range(list_prices),
              media: image(json['thumbnail_url']),
              options: options(json),
              variants: variants,
              tags: Array(json['tags']).presence
            }.compact
          end

          # What a cart can hold. A product with no option variants is bought
          # as its default variant, so that one stands in rather than leaving
          # the agent a product it cannot put in a cart. UCP features the
          # first, so the one the storefront leads with and prices from comes
          # first: the buy box's, else the default.
          #
          # @param json [Hash] a Store API product
          # @return [Array<Hash>] Store API variants
          def purchasable_variants(json)
            variants = Array(json['variants']).presence || [json['default_variant']].compact
            lead = json['buy_box_variant_id'] || json['default_variant_id']
            variants.partition { |variant| variant['id'] == lead }.flatten
          end

          # Every variant a cart can hold, as UCP variants.
          #
          # @param json [Hash] a Store API product
          # @return [Array<Hash>]
          def variants(json)
            purchasable_variants(json).map { |variant| variant(variant, json) }
          end

          # @param json [Hash] a Store API variant
          # @param product [Hash] the Store API product it belongs to
          # @return [Hash]
          def variant(json, product)
            options_text = json['options_text'].presence

            {
              id: json['id'],
              sku: json['sku'].presence,
              title: [product['name'], options_text].compact.join(' — '),
              description: { plain: options_text || product['name'].to_s },
              price: price(json['price']),
              list_price: price(json['original_price']),
              availability: { available: json['purchasable'] == true, status: availability_status(json) },
              options: Array(json['option_values']).map do |value|
                { name: value['option_type_label'] || value['option_type_name'], label: value['label'], id: value['id'] }.compact
              end.presence,
              media: image(json['thumbnail_url'])
            }.compact
          end

          # @param amount [String, nil] a canonical decimal string
          # @param currency [String, nil]
          # @return [Integer, nil]
          def minor(amount, currency)
            return if amount.blank? || currency.blank?

            Spree::Money::Rounding.to_minor_units(amount, currency)
          end

          # An amount the agent sent in minor units, as the canonical decimal
          # string the Store API filters by.
          #
          # @param units [Object] what the agent sent
          # @param currency [String]
          # @return [String, nil] nil when it is not a whole, positive number
          def major(units, currency)
            return unless (units.is_a?(Integer) || units.is_a?(String)) && units.to_s.match?(/\A\d{1,15}\z/)

            Spree::Money::Rounding.format(Spree::Money::Rounding.from_minor_units(units.to_i, currency), currency)
          end

          private

          def price(json)
            return if json.blank? || json['amount'].blank?

            { amount: minor(json['amount'], json['currency']), currency: json['currency'] }
          end

          def range(prices)
            return if prices.empty?

            { min: prices.min_by { |price| price[:amount] }, max: prices.max_by { |price| price[:amount] } }
          end

          def description(plain, html)
            { plain: plain.to_s, html: html.presence }.compact
          end

          def image(url)
            [{ type: 'image', url: url }] if url.present?
          end

          def options(json)
            values = Array(json['option_values'])

            Array(json['option_types']).map do |option_type|
              own = values.select { |value| value['option_type_id'] == option_type['id'] }
              { name: option_type['label'] || option_type['name'], values: own.map { |value| { id: value['id'], label: value['label'] } } }
            end.presence
          end

          def availability_status(json)
            if json['in_stock'] then 'in_stock'
            elsif json['preorder'] then 'preorder'
            elsif json['backorderable'] then 'backorder'
            else 'out_of_stock'
            end
          end
        end
      end
    end
  end
end
