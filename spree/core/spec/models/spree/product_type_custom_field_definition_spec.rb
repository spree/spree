require 'spec_helper'

RSpec.describe Spree::ProductTypeCustomFieldDefinition, type: :model do
  use_record_fixtures

  let(:product_type) { Spree::ProductType.create!(name: 'Baseball Cap 1') }

  describe 'validations' do
    it 'rejects a definition scoped to another resource' do
      order_definition = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::Order',
        key: 'order_notes',
        label: 'Order Notes'
      )
      join = Spree::ProductTypeCustomFieldDefinition.new(product_type: product_type, custom_field_definition: order_definition)

      expect(join).not_to be_valid
      expect(join.errors[:custom_field_definition]).
        to include('must be a custom field definition for products, or a line item field customers fill in')
    end

    it "touches the type's products when a line item field joins or leaves it" do
      product = spree_products(:shirt).tap { |product| product.update!(product_type: product_type) }
      product.update_columns(updated_at: 1.day.ago)
      line_item_definition = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::LineItem',
        key: 'engraving',
        label: 'Engraving',
        storefront_writable: true,
        store: product_type.store
      )

      expect { product_type.product_type_custom_field_definitions.create!(custom_field_definition: line_item_definition) }.
        to(change { product.reload.updated_at })
    end

    it 'takes a line item field customers fill in, and no other line item field' do
      line_item_definition = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::LineItem',
        key: 'engraving',
        label: 'Engraving',
        storefront_writable: true,
        store: product_type.store
      )
      join = Spree::ProductTypeCustomFieldDefinition.new(
        product_type: product_type,
        custom_field_definition: line_item_definition
      )

      expect(join).to be_valid
      expect(join).to be_line_item_field

      line_item_definition.update!(storefront_writable: false)
      expect(join).not_to be_valid
    end

    it 'rejects a definition owned by another store' do
      foreign = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        key: 'custom_field_4',
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        store: spree_stores(:other)
      )
      join = Spree::ProductTypeCustomFieldDefinition.new(product_type: product_type, custom_field_definition: foreign)

      expect(join).not_to be_valid
      expect(join.errors[:custom_field_definition]).to include('must belong to the same store')
    end
  end

  describe 'scopes' do
    it '.required returns only required rows' do
      required = Spree::ProductTypeCustomFieldDefinition.create!(
        custom_field_definition: Spree::CustomFieldDefinition.create!(namespace: 'custom', key: 'custom_field_4', label: 'Custom Field',
                                                                      field_type: 'Spree::CustomFields::ShortText', resource_type: 'Spree::Product',
                                                                      storefront_visible: true),
        product_type: product_type,
        required: true
      )
      Spree::ProductTypeCustomFieldDefinition.create!(
        custom_field_definition: Spree::CustomFieldDefinition.create!(namespace: 'custom', key: 'custom_field_5', label: 'Custom Field',
                                                                      field_type: 'Spree::CustomFields::ShortText', resource_type: 'Spree::Product',
                                                                      storefront_visible: true),
        product_type: product_type
      )

      expect(described_class.required).to eq([required])
    end

    it '.ordered sorts by sort_order' do
      second = Spree::ProductTypeCustomFieldDefinition.create!(
        custom_field_definition: Spree::CustomFieldDefinition.create!(namespace: 'custom', key: 'custom_field_6', label: 'Custom Field',
                                                                      field_type: 'Spree::CustomFields::ShortText', resource_type: 'Spree::Product',
                                                                      storefront_visible: true),
        product_type: product_type,
        sort_order: 2
      )
      first = Spree::ProductTypeCustomFieldDefinition.create!(
        custom_field_definition: Spree::CustomFieldDefinition.create!(namespace: 'custom', key: 'custom_field_7', label: 'Custom Field',
                                                                      field_type: 'Spree::CustomFields::ShortText', resource_type: 'Spree::Product',
                                                                      storefront_visible: true),
        product_type: product_type,
        sort_order: 1
      )

      expect(described_class.ordered).to eq([first, second])
    end
  end

  describe 'association from the product type' do
    it 'returns definitions in sort order' do
      later = Spree::ProductTypeCustomFieldDefinition.create!(
        custom_field_definition: Spree::CustomFieldDefinition.create!(namespace: 'custom', key: 'custom_field_8', label: 'Custom Field',
                                                                      field_type: 'Spree::CustomFields::ShortText', resource_type: 'Spree::Product',
                                                                      storefront_visible: true),
        product_type: product_type,
        sort_order: 5
      )
      earlier = Spree::ProductTypeCustomFieldDefinition.create!(
        custom_field_definition: Spree::CustomFieldDefinition.create!(namespace: 'custom', key: 'custom_field_9', label: 'Custom Field',
                                                                      field_type: 'Spree::CustomFields::ShortText', resource_type: 'Spree::Product',
                                                                      storefront_visible: true),
        product_type: product_type,
        sort_order: 1
      )

      expect(product_type.reload.custom_field_definitions).to eq(
        [earlier.custom_field_definition, later.custom_field_definition]
      )
    end
  end
end
