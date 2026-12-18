module Spree
  module AgentTools
    module Shopping
      # UCP `lookup_catalog`: several products at once, by product id,
      # variant id or handle. An id that matches nothing is named in an info
      # message, as the specification asks, rather than failing the lookup.
      #
      # Each id is one Store API read, the same one `get_product` makes, so
      # a search provider that cannot filter by id never answers with the
      # whole catalog instead.
      class LookupCatalog < Tool
        self.capability = :catalog_lookup

        # The specification asks a store to take at least this many.
        MAX_IDS = 10

        tool_name 'lookup_catalog'
        title 'Look up products'
        description "Read up to #{MAX_IDS} products at once by product id, variant id or handle. A variant id answers " \
                    'with that variant; a product id or handle with the product\'s featured variant. Each variant\'s ' \
                    'inputs say which id it matched. Prices are in minor units.'

        catalog_schema 'The ids to look up.', {
          'ids' => { 'type' => 'array', 'items' => { 'type' => 'string' }, 'description' => "1 to #{MAX_IDS} ids." }
        }, required: ['ids']

        def summary(arguments)
          "Look up #{Array(object(object(arguments)&.dig(:catalog))&.dig(:ids)).join(', ')}"
        end

        protected

        def answer(catalog)
          ids = Array(catalog[:ids]).grep(String).compact_blank.uniq
          if ids.empty? || ids.size > MAX_IDS
            return Ucp.error('invalid', "Send between 1 and #{MAX_IDS} ids.", capability, severity: 'recoverable', path: '$.catalog.ids')
          end

          params = localization(catalog).merge(expand: PRODUCT_EXPANSIONS)
          found = {}
          missing = []
          ids.each do |id|
            response = store_api('products', :show, id: id, params: params)
            next missing << id if response.status == 404
            return failure(response) unless response.success?

            (found[response.data['id']] ||= { json: response.data, inputs: [] })[:inputs] << id
          end

          {
            ucp: Ucp.envelope(capability),
            products: found.values.map { |entry| matched_product(entry[:json], entry[:inputs]) },
            messages: missing.map { |id| { type: 'info', code: 'not_found', content: id } }.presence
          }.compact
        end

        private

        # Only the variants an id matched, each saying which: a variant id
        # matches its variant exactly, and a product id or handle features
        # the product's first variant.
        def matched_product(json, inputs)
          variants = Ucp.purchasable_variants(json).map { |variant| Ucp.variant(variant, json) }
          featured = inputs.reject { |input| variants.any? { |variant| variant[:id] == input } }

          matched = variants.each_with_index.filter_map do |variant, index|
            matches = inputs.select { |input| input == variant[:id] }.map { |input| { id: input, match: 'exact' } }
            matches += featured.map { |input| { id: input, match: 'featured' } } if index.zero?
            variant.merge(inputs: matches) if matches.any?
          end

          Ucp.product(json, variants: matched)
        end
      end
    end
  end
end
