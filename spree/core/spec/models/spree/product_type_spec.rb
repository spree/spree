require 'spec_helper'

describe Spree::ProductType, type: :model do
  use_record_fixtures

  let(:new_record) { Spree::ProductType.new(name: 'Footwear') }

  it_behaves_like 'metadata'

  describe 'delivery profile template' do
    it 'stamps its profile onto products at creation' do
      profile = Spree::DeliveryProfiles::Shipping.create!(name: 'Delivery Profile 1')
      product_type = Spree::ProductType.create!(name: 'Baseball Cap 1', delivery_profile: profile)
      product = Spree::Product.create!(
        name: 'Product 1',
        sku: 'PRODUCT-1',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        store: profile.store,
        product_type: product_type
      )

      expect(product.delivery_profile).to eq(profile)
    end
  end

  describe 'deletion' do
    let(:product_type) { Spree::ProductType.create!(name: 'Baseball Cap 2') }

    it 'is restricted while products use the type' do
      spree_products(:shirt).tap { |product| product.update!(product_type: product_type) }

      expect(product_type.destroy).to be(false)
      expect(product_type.errors[:base]).to be_present
      expect(product_type.reload).to be_persisted
    end

    it 'destroys its joins when unused' do
      product_type.option_types << Spree::OptionType.create!(name: 'option-type-1', label: 'Option Type 1')

      expect { product_type.destroy }.to change(Spree::OptionTypeProductType, :count).by(-1)
    end
  end
  describe '#custom_field_definitions=' do
    let(:product_type) { Spree::ProductType.create!(name: 'Baseball Cap 3') }
    let(:existing) do
      Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        key: 'wattage'
      )
    end
    let(:incoming) do
      Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        key: 'voltage'
      )
    end

    before do
      Spree::ProductTypeCustomFieldDefinition.create!(product_type: product_type, custom_field_definition: existing)
    end

    it 'replaces the set' do
      product_type.update!(custom_field_definitions: [{ id: incoming.prefixed_id, required: true }])

      expect(product_type.reload.custom_field_definitions).to eq([incoming])
    end

    # The removal and the writes are one unit — a rejected payload must not
    # leave the type with neither its old joins nor its new ones.
    it 'keeps the existing joins when the payload names an unknown definition' do
      product_type.update(custom_field_definitions: [{ id: 'cfdef_nonexistent', required: true }])

      expect(product_type.reload.custom_field_definitions).to eq([existing])
      expect(product_type.errors[:custom_field_definitions]).to be_present
    end

    # Definitions are store-owned, so another store's is unknown here rather
    # than a join that fails silently on save.
    it 'refuses a definition owned by another store' do
      foreign = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        key: 'custom_field_3',
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        store: spree_stores(:other),
        resource_type: 'Spree::Product'
      )

      product_type.update(custom_field_definitions: [{ id: foreign.prefixed_id, required: true }])

      expect(product_type.reload.custom_field_definitions).to eq([existing])
      expect(product_type.errors[:custom_field_definitions]).to be_present
    end

    it 'refuses a definition that is not for products, without saving the type' do
      order_definition = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::Order',
        key: 'order_notes',
        label: 'Order Notes'
      )

      expect(product_type.update(name: 'Renamed', custom_field_definitions: [{ id: order_definition.prefixed_id }])).to be(false)

      expect(product_type.reload.custom_field_definitions).to eq([existing])
      expect(product_type.name).not_to eq('Renamed')
    end

    it 'takes a line item field customers fill in beside the product fields' do
      engraving = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::LineItem',
        key: 'engraving',
        label: 'Engraving',
        storefront_writable: true
      )

      product_type.update!(custom_field_definitions: [{ id: existing.prefixed_id }, { id: engraving.prefixed_id, required: true }])

      expect(product_type.reload.custom_field_definitions).to contain_exactly(existing, engraving)
      expect(product_type.product_type_custom_field_definitions.find_by(custom_field_definition: engraving)).to be_required
    end

    it 'applies the rows that resolve on a save that skips validation' do
      product_type.custom_field_definitions = [{ id: incoming.prefixed_id }, { id: 'cfdef_nonexistent' }]
      product_type.save(validate: false)

      expect(product_type.reload.custom_field_definitions).to eq([incoming])
    end

    it 'keeps a listed line item field after customers stop filling it in, so the type can still be edited' do
      engraving = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::LineItem',
        key: 'engraving',
        label: 'Engraving',
        storefront_writable: true
      )
      product_type.update!(custom_field_definitions: [{ id: engraving.prefixed_id }])
      engraving.update!(storefront_writable: false)

      expect(product_type.update(name: 'Renamed', custom_field_definitions: [{ id: engraving.prefixed_id, required: true }])).to be(true)
      expect(product_type.product_type_custom_field_definitions.sole).to be_required
    end

    it 'saves a new assignment after an earlier one was refused' do
      expect(product_type.update(custom_field_definitions: [{ id: 'cfdef_nonexistent' }])).to be(false)

      product_type.custom_field_definitions = []
      expect(product_type.save).to be(true)
    end

    it "touches the type's products once when its line item fields are replaced" do
      spree_products(:shirt).tap { |product| product.update!(product_type: product_type) }
      engraving = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::LineItem',
        key: 'engraving',
        label: 'Engraving',
        storefront_writable: true
      )
      gift_note = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::LineItem',
        label: 'Engraving',
        storefront_writable: true,
        key: 'gift_note'
      )
      allow(Spree::Product).to receive(:where).and_call_original

      expect do
        product_type.update!(custom_field_definitions: [{ id: engraving.prefixed_id }, { id: gift_note.prefixed_id }])
      end.to(change { product_type.products.first.reload.updated_at })
      expect(Spree::Product).not_to have_received(:where).with(product_type_id: product_type.id)
    end

    it 'loses a row when its definition is deleted' do
      expect { existing.destroy! }.to change { product_type.product_type_custom_field_definitions.count }.from(1).to(0)
    end
  end
end
