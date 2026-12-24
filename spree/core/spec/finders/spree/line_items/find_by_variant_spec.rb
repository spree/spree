require 'spec_helper'

RSpec.describe Spree::LineItems::FindByVariant do
  use_record_fixtures

  let(:store) { @default_store }
  let(:cart) { spree_carts(:empty) }
  let(:product_type) { Spree::ProductType.create!(name: 'Baseball Cap 1', store: store) }
  let(:product) { spree_products(:shirt).tap { |product| product.update!(product_type: product_type) } }
  let(:variant) { product.default_variant }
  let!(:engraving) do
    Spree::CustomFieldDefinition.create!(
      field_type: 'Spree::CustomFields::ShortText',
      storefront_visible: true,
      resource_type: 'Spree::LineItem',
      key: 'engraving',
      label: 'Engraving',
      storefront_writable: true,
      store: store,
      namespace: 'custom'
    )
  end
  let!(:plain_line) { Spree::LineItem.create!(quantity: 1, price: 10, cart: cart, variant: variant) }
  let!(:engraved_line) { Spree::LineItem.create!(quantity: 1, price: 10, cart: cart, variant: variant) }

  before do
    product_type.product_type_custom_field_definitions.create!(custom_field_definition: engraving)
    engraved_line.set_custom_field(engraving, 'Anna')
  end

  def find(custom_fields = nil)
    described_class.new.execute(owner: cart.reload, variant: variant, custom_fields: custom_fields)
  end

  it 'matches a line without fields when none are sent' do
    expect(find).to eq(plain_line)
  end

  it 'matches the line holding the same values' do
    expect(find([{ key: 'custom.engraving', value: 'Anna' }])).to eq(engraved_line)
  end

  it 'matches no line when the values differ' do
    expect(find([{ key: 'custom.engraving', value: 'Ben' }])).to be_nil
  end

  it "keeps a line holding a field the product's type no longer lists apart from a plain add" do
    product_type.product_type_custom_field_definitions.delete_all

    expect(find).to eq(plain_line)
  end

  it 'keeps a line apart after its field stops being one customers fill in' do
    engraving.update!(storefront_writable: false)

    expect(find).to eq(plain_line)
  end

  it 'reads lines already loaded on the cart' do
    cart.line_items.load

    expect(described_class.new.execute(owner: cart, variant: variant, custom_fields: [{ key: 'custom.engraving', value: 'Anna' }])).
      to eq(engraved_line)
  end
end
