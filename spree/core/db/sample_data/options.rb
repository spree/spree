store = Spree::Current.store

color = Spree::OptionType.for_store(store).find_or_initialize_by(name: 'color')
color.label = 'Color'
color.kind = 'color_swatch'
color.save!

# Every color the sample products use, with a swatch. Created before the
# products import, which reuses a value by name. Two-tone finishes show
# their dominant color.
{
  'Black' => '#000000',
  'Black and Blue' => '#1F3A93',
  'Black and Red' => '#B22222',
  'Blue' => '#1E66D0',
  'Blue and White' => '#4A90E2',
  'Chrome' => '#D7D8DA',
  'Dark Blue' => '#1B2A4A',
  'Dark Grey' => '#4A4A4A',
  'Graphite' => '#383838',
  'Grey' => '#8E8E8E',
  'Grey and White' => '#BDBDBD',
  'Gunmetal' => '#2A3439',
  'Matte Black' => '#1C1C1C',
  'Mint' => '#98E2C6',
  'Pink' => '#F4A7B9',
  'Purple and White' => '#8E6BBF',
  'Rose Gold' => '#B76E79',
  'Silver' => '#C0C0C0',
  'Stainless Steel' => '#CFD4D9',
  'Steel Grey' => '#71797E',
  'White' => '#FFFFFF',
  'White and Grey' => '#EDEDED'
}.each_with_index do |(label, color_code), index|
  value = color.option_values.find_or_initialize_by(name: label.parameterize)
  value.label = label
  value.color_code = color_code
  value.position = index + 1
  value.save!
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
