require 'spec_helper'

RSpec.describe Spree::ProductTypes::ApplyToProducts do
  use_record_fixtures

  subject(:apply) { described_class.call(product_type: product_type) }

  let(:size) { Spree::OptionType.create!(label: 'Option Type 1', name: 'size') }
  let(:category) { Spree::Category.create!(name: 'Category 1') }
  let(:product_type) { Spree::ProductType.create!(name: 'Baseball Cap 1') }

  describe 'option types' do
    before { product_type.option_types << size }

    it 'adds the missing option type to existing products' do
      product = spree_products(:shirt)
      product.update_column(:product_type_id, product_type.id)

      expect(apply.value).to eq(1)
      expect(product.reload.option_types).to eq([size])
    end

    it 'keeps option types the product already had' do
      color = Spree::OptionType.create!(label: 'Option Type 2', name: 'color')
      product = Spree::Product.create!(
        name: 'Product 1',
        sku: 'PRODUCT-1',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        option_types: [color]
      )
      product.update_column(:product_type_id, product_type.id)

      apply

      expect(product.reload.option_types).to match_array([color, size])
    end

    it 'continues each product position sequence' do
      color = Spree::OptionType.create!(label: 'Option Type 3', name: 'color')
      product = Spree::Product.create!(
        name: 'Product 2',
        sku: 'PRODUCT-2',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        option_types: [color]
      )
      product.update_column(:product_type_id, product_type.id)

      apply

      positions = product.reload.product_option_types.order(:position).pluck(:option_type_id, :position)
      expect(positions).to eq([[color.id, 1], [size.id, 2]])
    end

    it 'leaves products of other types alone' do
      other_product = spree_products(:shirt).tap do |product|
        product.update!(product_type: Spree::ProductType.create!(
          name: 'Baseball Cap 2'
        ))
      end

      apply

      expect(other_product.reload.option_types).to be_empty
    end

    it 'is idempotent' do
      product = spree_products(:shirt)
      product.update_column(:product_type_id, product_type.id)

      apply
      second_run = described_class.call(product_type: product_type)

      expect(second_run.value).to eq(0)
      expect(product.reload.option_types).to eq([size])
    end
  end

  describe 'categories' do
    before { product_type.categories << category }

    it 'adds the missing category to existing products' do
      product = spree_products(:shirt)
      product.update_column(:product_type_id, product_type.id)

      expect(apply.value).to eq(1)
      expect(product.reload.categories).to eq([category])
    end

    it 'keeps the category products count correct' do
      product = spree_products(:shirt)
      product.update_column(:product_type_id, product_type.id)

      apply

      expect(category.reload.products_count).to eq(1)
    end

    it 'does not duplicate an existing link' do
      product = spree_products(:shirt).tap { |product| product.update!(categories: [category]) }
      product.update_column(:product_type_id, product_type.id)

      apply

      expect(product.reload.categories).to eq([category])
      expect(category.reload.products_count).to eq(1)
    end

    context 'events', events: true do
      before { Spree::Events.reset! }
      after { Spree::Events.reset! }

      def created_events
        published = []
        Spree::Events.subscribe('product_category.created', async: false) { |event| published << event }
        Spree::Events.activate!
        yield
        published
      end

      it 'publishes product_category.created for each product it categorises' do
        products = [spree_products(:shirt), spree_products(:cap)]
        products.each { |product| product.update_column(:product_type_id, product_type.id) }

        published = created_events { apply }

        memberships = Spree::ProductCategory.where(category_id: category.id, product_id: products.map(&:id))
        expect(published.map { |event| event.payload['id'] }).to match_array(memberships.map(&:prefixed_id))
      end

      it 'says nothing about a product already in the category' do
        product = spree_products(:shirt).tap { |product| product.update!(categories: [category]) }
        product.update_column(:product_type_id, product_type.id)

        expect(created_events { apply }).to be_empty
      end
    end
  end

  describe 'when the type defines nothing' do
    it 'reports no changes' do
      spree_products(:shirt).tap { |product| product.update!(product_type: product_type) }

      expect(apply.value).to eq(0)
    end
  end

  it 'counts each product once when both option types and categories are added' do
    product_type.option_types << size
    product_type.categories << category
    product = spree_products(:shirt)
    product.update_column(:product_type_id, product_type.id)

    expect(apply.value).to eq(1)
  end
  describe 'store boundaries' do
    let(:other_store) { spree_stores(:other) }

    it 'does not attach a category belonging to another store' do
      foreign_category = Spree::Category.create!(name: 'Category 2', store: other_store)
      product_type.categories << foreign_category
      product_type.categories << category
      product = spree_products(:shirt)
      product.update_column(:product_type_id, product_type.id)

      apply

      expect(product.reload.categories).to eq([category])
    end

    it 'leaves another store\'s products alone even if they carry the type' do
      product_type.option_types << size
      foreign_product = spree_products(:elsewhere)
      foreign_product.update_column(:product_type_id, product_type.id)

      apply

      expect(foreign_product.reload.option_types).to be_empty
    end
  end
end
