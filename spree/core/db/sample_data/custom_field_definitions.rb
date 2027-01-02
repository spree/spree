store = Spree::Current.store

{
  'composition' => 'Composition',
  'dimensions' => 'Dimensions',
  'details' => 'Details',
  'care' => 'Care',
  'origin' => 'Made in'
}.each do |key, label|
  store.custom_field_definitions.find_or_create_by!(
    namespace: 'custom',
    key: key,
    resource_type: 'Spree::Product'
  ) do |definition|
    definition.label = label
    definition.storefront_visible = true
  end
end
