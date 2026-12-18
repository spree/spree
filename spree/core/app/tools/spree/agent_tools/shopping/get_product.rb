module Spree
  module AgentTools
    module Shopping
      # UCP `get_product`: one product with every variant a cart can hold.
      class GetProduct < Tool
        self.capability = :catalog_lookup

        tool_name 'get_product'
        title 'Get a product'
        description 'Read one product in full by its id, a variant\'s id or its handle, with its options and every ' \
                    'variant that can be bought. Prices are in minor units. Pass selected options, e.g. ' \
                    '[{"name": "Color", "label": "Blue"}], to list the matching variants first.'

        catalog_schema 'The product to read.', {
          'id' => { 'type' => 'string', 'description' => 'A product id (prod_…), a variant id (variant_…) or a handle.' },
          'selected' => {
            'type' => 'array',
            'description' => 'Options the shopper chose, which put the variants that have them first.',
            'items' => { 'type' => 'object', 'properties' => { 'name' => { 'type' => 'string' }, 'label' => { 'type' => 'string' } } }
          }
        }, required: ['id']

        def summary(arguments)
          "Look up #{object(object(arguments)&.dig(:catalog))&.dig(:id)}"
        end

        protected

        def answer(catalog)
          id = catalog[:id]
          return Ucp.error('not_found', 'Send the id of a product to read.', capability, path: '$.catalog.id') unless id.is_a?(String)

          response = store_api('products', :show, id: id, params: localization(catalog).merge(expand: PRODUCT_EXPANSIONS))
          return failure(response) unless response.success?

          json = response.data
          variants = Ucp.purchasable_variants(json).map { |variant| Ucp.variant(variant, json) }
          { ucp: Ucp.envelope(capability), product: Ucp.product(json, variants: ordered(variants, catalog[:selected])) }
        end

        private

        # The variants with the most of the chosen options first; the
        # specification makes the first variant the one to feature.
        def ordered(variants, selected)
          chosen = Array(selected).filter_map { |option| object(option)&.values_at(:name, :label) }
          return variants if chosen.empty?

          variants.sort_by.with_index do |variant, index|
            matches = Array(variant[:options]).count { |option| chosen.include?([option[:name], option[:label]]) }
            [-matches, index]
          end
        end
      end
    end
  end
end
