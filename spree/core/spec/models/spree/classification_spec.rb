require 'spec_helper'

module Spree
  describe ProductCategory, type: :model do
    use_record_fixtures :catalog

    let(:store) { @default_store }

    # Regression test for #3494
    let(:taxon_with_5_products) do
      Spree::Category.create!(name: 'Category 1', products: spree_products(:cap, :belt, :scarf, :gloves, :boots))
    end

    it 'cannot link the same category to the same product more than once' do
      product = spree_products(:shirt)
      category = Spree::Category.create!(name: 'Category 2')
      expect { product.categories << category }.not_to raise_error
      expect { product.categories << category }.to raise_error(ActiveRecord::RecordInvalid)
    end

    def positions_to_be_valid(category)
      positions = category.reload.product_categories.map(&:position)
      expect(positions).to eq((1..category.product_categories.count).to_a)
    end

    context 'removing product from category' do
      before do
        p = taxon_with_5_products.products[1]
        expect(p.product_categories.first.position).to eq(2)
        taxon_with_5_products.products.destroy(p)
      end

      it 'resets positions' do
        expect positions_to_be_valid(taxon_with_5_products)
      end
    end

    context "replacing category's products" do
      before do
        products = taxon_with_5_products.products.to_a
        products.pop(1)
        taxon_with_5_products.products = products
        taxon_with_5_products.save!
      end

      it 'resets positions' do
        expect positions_to_be_valid(taxon_with_5_products)
      end
    end

    context 'removing category from product' do
      before do
        p = taxon_with_5_products.products[1]
        p.categories.destroy(taxon_with_5_products)
        p.save!
      end

      it 'resets positions' do
        expect positions_to_be_valid(taxon_with_5_products)
      end
    end

    context "replacing product's categories" do
      before do
        p = taxon_with_5_products.products[1]
        p.categories = []
        p.save!
      end

      it 'resets positions' do
        expect positions_to_be_valid(taxon_with_5_products)
      end
    end

    context 'destroying classification' do
      before do
        classification = taxon_with_5_products.product_categories[1]
        classification.destroy
      end

      it 'resets positions' do
        expect positions_to_be_valid(taxon_with_5_products)
      end
    end

    describe 'counter cache' do
      let(:category) { Spree::Category.create!(name: 'Category 3') }
      let(:product) { spree_products(:shirt) }

      # The direct category-side classification_count was dropped in 6.0; the category
      # now tracks membership via the descendant-inclusive products_count, kept in
      # sync by the ProductCategory create/destroy callbacks (a leaf category's
      # products_count equals its direct count).
      describe 'products_count on category' do
        it 'increments when a classification is created' do
          expect {
            Spree::ProductCategory.create!(category: category, product: product)
          }.to change { category.reload.products_count }.from(0).to(1)
        end

        it 'decrements when a classification is destroyed' do
          classification = Spree::ProductCategory.create!(category: category, product: product)
          expect {
            classification.destroy
          }.to change { category.reload.products_count }.from(1).to(0)
        end
      end

      describe 'categories_count on product' do
        it 'increments when a classification is created' do
          expect {
            Spree::ProductCategory.create!(category: category, product: product)
          }.to change { product.reload.categories_count }.from(0).to(1)
        end

        it 'decrements when a classification is destroyed' do
          classification = Spree::ProductCategory.create!(category: category, product: product)
          expect {
            classification.destroy
          }.to change { product.reload.categories_count }.from(1).to(0)
        end
      end
    end

    describe '.grouped_category_ids_for_products' do
      let(:category1) { Spree::Category.create!(name: 'Category 4') }
      let(:category2) { Spree::Category.create!(name: 'Category 5') }
      let(:category3) { Spree::Category.create!(name: 'Category 6') }
      let(:product1) { spree_products(:shirt) }
      let(:product2) { spree_products(:cap) }
      let!(:classification1) { Spree::ProductCategory.create!(category: category1, product: product1) }
      let!(:classification2) { Spree::ProductCategory.create!(category: category2, product: product1) }
      let!(:classification3) { Spree::ProductCategory.create!(category: category3, product: product2) }
      let(:expected_result) { [[product1.id, "#{category1.id},#{category2.id}"], [product2.id, category3.id.to_s]] }
      let(:product_ids) { [product1.id, product2.id] }
      let(:taxon_groups) { [category1.id, category2.id, category3.id] }

      it 'returns the correct category ids' do
        expect(described_class.grouped_category_ids_for_products(product_ids, taxon_groups)).to eq(expected_result)
      end

      context 'when empty category groups' do
        let(:taxon_groups) { [] }

        it 'returns an empty array' do
          expect(described_class.grouped_category_ids_for_products(product_ids, taxon_groups)).to eq([])
        end
      end

      context 'when empty product ids' do
        let(:product_ids) { [] }

        it 'returns an empty array' do
          expect(described_class.grouped_category_ids_for_products(product_ids, taxon_groups)).to eq([])
        end
      end
    end
  end
end
