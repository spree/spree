require 'spec_helper'

describe Spree::CustomFields::RichText, type: :model do
  use_record_fixtures :catalog

  let(:custom_field_definition) do
    Spree::CustomFieldDefinition.create!(
      namespace: 'custom',
      resource_type: 'Spree::Product',
      storefront_visible: true,
      field_type: 'Spree::CustomFields::RichText',
      key: 'content',
      label: 'Content'
    )
  end
  let(:product) { spree_products(:shirt) }
  let(:custom_field) do
    described_class.new(resource: product, custom_field_definition: custom_field_definition,
                        value: '<p>Rich text with <strong>formatting</strong></p>')
  end

  describe '#serialize_value' do
    it 'returns the stored HTML' do
      expect(custom_field.serialize_value).to eq('<p>Rich text with <strong>formatting</strong></p>')
    end
  end

  describe '#csv_value' do
    it 'strips the markup' do
      expect(custom_field.csv_value).to eq('Rich text with formatting')
      expect(custom_field.display_value).to eq('Rich text with formatting')
    end

    it 'returns an empty string when there is no value' do
      custom_field.value = nil
      expect(custom_field.csv_value).to eq('')
    end
  end

  describe '#display_value' do
    it 'keeps paragraphs and line breaks apart' do
      custom_field.value = '<p>Happy birthday</p><p>Love,<br>Mom</p>'

      expect(custom_field.display_value).to eq("Happy birthday\nLove,\nMom")
    end
  end

  describe 'sanitization' do
    it 'strips dangerous markup on save' do
      custom_field.value = '<p>ok</p><script>alert(1)</script>'
      custom_field.save!

      expect(custom_field.reload.value).to include('<p>ok</p>')
      expect(custom_field.value).not_to include('<script>')
    end
  end
end
