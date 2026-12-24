require 'spec_helper'

describe Spree::CustomFields::Boolean, type: :model do
  let(:custom_field_definition) do
    Spree::CustomFieldDefinition.create!(
      namespace: 'custom',
      resource_type: 'Spree::Product',
      storefront_visible: true,
      field_type: 'Spree::CustomFields::Boolean',
      key: 'featured',
      label: 'Featured'
    )
  end
  let(:custom_field) { described_class.new(custom_field_definition: custom_field_definition, value: 'true') }

  describe 'normalizes' do
    it 'normalizes the boolean value' do
      custom_field.value = '0'
      expect(custom_field.value).to eq('false')
      custom_field.value = '1'
      expect(custom_field.value).to eq('true')
    end
  end

  describe '#serialize_value' do
    it 'returns the boolean value' do
      expect(custom_field.serialize_value).to eq(true)
    end
  end

  describe '#csv_value' do
    it 'returns the boolean value' do
      expect(custom_field.csv_value).to eq('Yes')
    end
  end

  describe '#display_value' do
    it 'reads as Yes or No, never as a raw boolean' do
      expect(custom_field.display_value).to eq('Yes')
    end
  end
end
