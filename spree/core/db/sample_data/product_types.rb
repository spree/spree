# One product type per department of the demo catalog. They share the fields every
# home product has and differ in which ones they require: care matters for
# textiles, construction details for furniture and lighting.
#
# Runs before the product import, which resolves the CSV's product_type column
# by name. Without this file the import would still create the types, but they
# would carry no option types or custom field schema.
#
# Categories are attached afterwards by product_type_categories.rb — the import
# is what creates them, so there is nothing to link to at this point.
store = Spree::Current.store

color_option_type = Spree::OptionType.for_store(store).find_by(name: 'color')

definitions = store.custom_field_definitions.where(
  namespace: 'custom',
  resource_type: 'Spree::Product'
).index_by(&:key)

# `required` is advisory — the dashboard marks the field, nothing rejects a
# blank value. It still says which fields the type considers essential.
product_types = [
  {
    name: 'Bedroom',
    required_fields: %w[composition dimensions care],
    optional_fields: %w[details origin]
  },
  {
    name: 'Bath',
    required_fields: %w[composition care],
    optional_fields: %w[dimensions details origin]
  },
  {
    name: 'Kitchen',
    required_fields: %w[composition dimensions care],
    optional_fields: %w[details origin]
  },
  {
    name: 'Decor',
    required_fields: %w[composition dimensions],
    optional_fields: %w[care details origin]
  },
  {
    name: 'Lighting',
    required_fields: %w[composition dimensions details],
    optional_fields: %w[care origin]
  },
  {
    name: 'Furniture',
    required_fields: %w[composition dimensions details],
    optional_fields: %w[care origin]
  },
  {
    name: 'Fragrance',
    required_fields: %w[composition details],
    optional_fields: %w[dimensions care origin]
  },
  {
    name: 'Kids',
    required_fields: %w[composition care],
    optional_fields: %w[dimensions details origin]
  }
]

product_types.each do |attributes|
  product_type = store.product_types.find_or_initialize_by(name: attributes[:name])
  product_type.save!

  # Copied onto every product created with this type, so only the option all of
  # them have. The import adds size, scent and the rest where a product uses them.
  if color_option_type.present? && product_type.option_types.exclude?(color_option_type)
    product_type.option_types << color_option_type
  end

  # One pass: required fields first, so sort_order falls out of the position
  # in the merged list rather than needing an offset.
  fields = attributes[:required_fields].map { |key| [key, true] } +
           attributes[:optional_fields].map { |key| [key, false] }

  fields.each_with_index do |(key, required), index|
    definition = definitions[key]
    next if definition.nil?

    join = product_type.product_type_custom_field_definitions.
           find_or_initialize_by(custom_field_definition_id: definition.id)
    join.required = required
    join.sort_order = index
    join.save!
  end
end
