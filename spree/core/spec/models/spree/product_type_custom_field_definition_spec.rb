require 'spec_helper'

RSpec.describe Spree::ProductTypeCustomFieldDefinition, type: :model do
  use_record_fixtures

  let(:product_type) { Spree::ProductType.create!(name: 'Baseball Cap 1') }

  describe 'validations' do
    it 'rejects a definition scoped to another resource' do
      order_definition = create_custom_field_definition(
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
      line_item_definition = create_custom_field_definition(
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
      line_item_definition = create_custom_field_definition(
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
      foreign = create_custom_field_definition(
        key: 'custom_field_4',
        label: 'Custom Field',
        store: spree_stores(:other)
      )
      join = Spree::ProductTypeCustomFieldDefinition.new(product_type: product_type, custom_field_definition: foreign)

      expect(join).not_to be_valid
      expect(join.errors[:custom_field_definition]).to include('must belong to the same store')
    end
  end
end
