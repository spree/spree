require 'spec_helper'

describe Spree::CustomFields::Number, type: :model do
  use_record_fixtures :catalog

  let(:product) { spree_products(:shirt) }
  let(:custom_field_definition) do
    Spree::CustomFieldDefinition.create!(
      namespace: 'custom',
      resource_type: 'Spree::Product',
      storefront_visible: true,
      field_type: 'Spree::CustomFields::Number',
      key: 'priority',
      label: 'Priority'
    )
  end
  let(:custom_field) { described_class.new(custom_field_definition: custom_field_definition, value: '123', resource: product) }

  describe 'Validations' do
    it 'returns false if the value is not a number' do
      custom_field.value = 'not a number'
      expect(custom_field.valid?).to be false
    end
  end

  describe 'range rules' do
    it 'checks the value against min and max' do
      custom_field_definition.update!(validations: { min: 0, max: 100.5 })

      expect(custom_field).to be_invalid
      custom_field.value = '100.5'
      expect(custom_field).to be_valid
      custom_field.value = '-1'
      expect(custom_field).to be_invalid
    end
  end

  describe '#serialize_value' do
    it 'returns the number' do
      expect(custom_field.valid?).to be true
      expect(custom_field.serialize_value).to be_kind_of(BigDecimal)
      expect(custom_field.serialize_value).to eq(123)
    end
  end

  describe '#csv_value' do
    it 'returns the number as a string' do
      expect(custom_field.csv_value).to be_kind_of(String)
      expect(custom_field.csv_value).to eq('123.0')
    end
  end
end
