require 'spec_helper'

RSpec.describe Spree::CollectionRules::CustomField, type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:collection) do
    Spree::Collection.create!(
      name: 'Automatic Collection 1',
      automatic: true,
      rules_match_policy: 'all',
      store: store
    )
  end
  let(:material) do
    Spree::CustomFieldDefinition.create!(
      namespace: 'custom',
      key: 'custom_field_1',
      label: 'Custom Field',
      field_type: 'Spree::CustomFields::ShortText',
      resource_type: 'Spree::Product',
      storefront_visible: true,
      store: store,
      collection_condition: true
    )
  end
  let(:weight) do
    Spree::CustomFieldDefinition.create!(
      namespace: 'custom',
      resource_type: 'Spree::Product',
      storefront_visible: true,
      field_type: 'Spree::CustomFields::Number',
      key: 'priority',
      label: 'Priority',
      store: store,
      collection_condition: true
    )
  end
  let(:hidden) do
    Spree::CustomFieldDefinition.create!(
      namespace: 'custom',
      key: 'custom_field_3',
      label: 'Custom Field',
      field_type: 'Spree::CustomFields::ShortText',
      resource_type: 'Spree::Product',
      storefront_visible: true,
      store: store
    )
  end
  let!(:linen) { spree_products(:shirt) }
  let!(:wool) { spree_products(:cap) }
  let(:scope) { store.products.where(id: [linen.id, wool.id]) }

  before do
    Spree::CustomField.create!(
      type: 'Spree::CustomFields::ShortText',
      resource: linen,
      custom_field_definition: material,
      value: 'Linen blend'
    )
    Spree::CustomField.create!(
      type: 'Spree::CustomFields::ShortText',
      resource: wool,
      custom_field_definition: material,
      value: 'Wool'
    )
    Spree::CustomFields::Number.create!(resource: linen, custom_field_definition: weight, value: 120)
    Spree::CustomFields::Number.create!(resource: wool, custom_field_definition: weight, value: 450)
  end

  def rule(definition, **attributes)
    described_class.new(
      match_policy: 'is_equal_to',
      collection: collection,
      preferred_custom_field_definition_id: definition.prefixed_id,
      **attributes
    )
  end

  it 'compares text fields as text' do
    expect(rule(material, match_policy: 'contains', value: 'linen').apply(store.products)).to contain_exactly(linen)
    expect(rule(material, match_policy: 'is_not_equal_to', value: 'Wool').apply(scope)).to contain_exactly(linen)
  end

  it 'compares number fields as numbers' do
    expect(rule(weight, match_policy: 'greater_than', value: '200').apply(store.products)).to contain_exactly(wool)
    expect(rule(weight, match_policy: 'less_than', value: '200').apply(store.products)).to contain_exactly(linen)
  end

  it 'skips stored values that are not numbers' do
    blank = spree_products(:belt)
    Spree::CustomField.insert_all([{ type: 'Spree::CustomFields::Number', resource_type: 'Spree::Product', resource_id: blank.id,
                                     custom_field_definition_id: weight.id, value: '', created_at: Time.current, updated_at: Time.current }])

    expect(rule(weight, match_policy: 'greater_than', value: '200').apply(store.products)).to contain_exactly(wool)
  end

  it 'only accepts definitions marked as collection conditions' do
    expect(rule(hidden, value: 'x')).not_to be_valid
  end

  it 'refuses relations the field type does not support' do
    expect(rule(material, match_policy: 'greater_than', value: '1')).not_to be_valid
    expect(rule(weight, match_policy: 'contains', value: '1')).not_to be_valid
    expect(rule(weight, match_policy: 'greater_than', value: 'heavy')).not_to be_valid
  end
end
