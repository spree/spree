store = Spree::Current.store

# Every value the catalog uses, in the order a shopper should see them. The
# import would create them too, but without swatch colors and in file order.
option_types = [
  {
    label: 'Color',
    kind: 'color_swatch',
    values: {
      'White' => '#FFFFFF', 'Ivory' => '#F0E9DB', 'Oat' => '#D8CBB5', 'Sand' => '#CDB899', 'Natural' => '#C9A877',
      'Blush' => '#E3BFB3', 'Clay' => '#B8694A', 'Rust' => '#A4512F', 'Sage' => '#9CAF88', 'Olive' => '#70714A',
      'Forest' => '#2F4A3A', 'Mist' => '#AFBFC9', 'Charcoal' => '#45464A', 'Black' => '#111111', 'Oak' => '#C69C6D',
      'Walnut' => '#6B4A33', 'Brass' => '#B7924E', 'Silver' => '#C0C0C0', 'Clear' => '#EAF4F8', 'Amber' => '#B8742C',
      'Smoke' => '#7C7A77'
    }
  },
  {
    label: 'Size',
    kind: 'buttons',
    values: ['Washcloth', 'Hand', 'Bath', 'Standard', 'Toddler', 'Twin', 'Queen', 'King', 'S/M', 'L/XL',
             '60 x 90 in', '60 x 120 in', '5 x 8 ft', '8 x 10 ft', '9 x 12 ft']
  },
  { label: 'Length', kind: 'buttons', values: ['84 in', '96 in', '108 in'] },
  { label: 'Age', kind: 'buttons', values: ['1 to 2 years', '3 to 5 years', '6 to 8 years'] },
  { label: 'Scent', kind: 'buttons', values: ['Fig Leaf', 'Cedar Smoke', 'Bergamot Linen'] },
  # Plain numbers: the gift card is priced in several currencies, so a currency
  # symbol in the label would be wrong for all but one of them.
  { name: 'gift-card-amount', label: 'Amount', kind: 'buttons', values: %w[25 50 100] }
]

option_types.each do |attributes|
  option_type = Spree::OptionType.for_store(store).find_or_initialize_by(name: attributes[:name] || attributes[:label].parameterize)
  option_type.update!(label: attributes[:label], kind: attributes[:kind]) if option_type.new_record?

  attributes[:values].each do |label, color_code|
    option_value = option_type.option_values.find_or_initialize_by(name: label.parameterize)
    option_value.label = label if option_value.new_record?
    option_value.color_code = color_code if option_value.color_code.blank?
    option_value.save! if option_value.changed?
  end
end

# Condition — new / refurbished / used. An option type rather than a column
# because that is exactly what it is: an axis that splits a product into
# variants, which hands it the whole option machinery for free (label
# kinds, positions, storefront pickers and facets) and gives a marketplace a
# new buy box and a used buy box on the same listing at no extra cost
# (docs/plans/6.0-multi-vendor-marketplace.md, Decision 11).
#
# Sample data, not a seed: nothing in core keys on the word "condition" — the
# buy box groups by whatever option values it is given — so a store that
# sells only new goods should not find this on a fresh install. A marketplace
# that wants its sellers to describe condition the same way loads it, or
# creates its own.
condition = Spree::OptionType.for_store(store).find_or_initialize_by(name: 'condition')
condition.label = 'Condition'
condition.kind = 'buttons'
condition.filterable = true
condition.save!

%w[new refurbished used].each_with_index do |value, index|
  next if condition.option_values.exists?(name: value)

  condition.option_values.create!(name: value, label: value.capitalize, position: index + 1)
end
