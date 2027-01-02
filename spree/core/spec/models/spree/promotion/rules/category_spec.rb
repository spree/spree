require 'spec_helper'

describe Spree::Promotion::Rules::Category, type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:promotion) { Spree::Promotion.create!(name: 'Promo', code: 'CODE-1', starts_at: 1.hour.ago) }
  let(:rule) { Spree::Promotion::Rules::Category.create!(promotion: promotion) }

  describe '#eligible?(order)' do
    let(:category) { Spree::Category.create!(name: 'first') }
    let(:category2) { Spree::Category.create!(name: 'second') }
    let(:order) { spree_orders(:draft) }

    it 'matches no order while no category is picked' do
      expect(rule).not_to be_eligible(order)
    end

    context 'with any match policy' do
      before do
        rule.preferred_match_policy = 'any'
      end

      it 'is eligible if order does has any preferred category' do
        order.products.first.categories << category
        rule.categories << category
        expect(rule).to be_eligible(order)
      end

      context 'when order contains items from different taxons' do
        before do
          order.products.first.categories << category
          rule.categories << category
        end

        it 'acts on a product within the eligible category' do
          expect(rule).to be_actionable(order.line_items.last)
        end

        it 'does not act on a product in another category' do
          shirt = spree_products(:shirt).tap { |product| product.update!(categories: [category2]) }
          order.line_items << Spree::LineItem.new(variant: shirt.default_variant, quantity: 1, price: 10)
          expect(rule).not_to be_actionable(order.line_items.last)
        end
      end

      context 'when order does not have any preferred category' do
        before { rule.categories << category2 }

        it { expect(rule).not_to be_eligible(order) }
        it 'sets an error message' do
          rule.eligible?(order)
          expect(rule.eligibility_errors.full_messages.first).
            to eq 'You need to add a product from an applicable category before applying this coupon code.'
        end
      end

      context 'when a product has a category child of a category rule' do
        before do
          category.children << category2
          order.products.first.categories << category2
          rule.categories << category2
        end

        it { expect(rule).to be_eligible(order) }
      end
    end

    context 'with all match policy' do
      before do
        rule.preferred_match_policy = 'all'
      end

      it 'is eligible order has all preferred taxons' do
        order.products.first.categories << category2
        order.products.last.categories << category

        rule.categories = [category, category2]

        expect(rule).to be_eligible(order)
      end

      context 'when order does not have all preferred taxons' do
        before { rule.categories << category }

        it { expect(rule).not_to be_eligible(order) }
        it 'sets an error message' do
          rule.eligible?(order)
          expect(rule.eligibility_errors.full_messages.first).
            to eq 'You need to add a product from all applicable categories before applying this coupon code.'
        end
      end

      context 'when a product has a category child of a category rule' do
        let(:category3) { Spree::Category.create!(name: 'Category 3') }

        before do
          category.children << category2
          order.products.first.categories << category2
          order.products.last.categories << category3
          rule.categories << category2
          rule.categories << category3
        end

        it { expect(rule).to be_eligible(order) }
      end
    end

    context 'with none match policy' do
      let(:order) { spree_orders(:draft_pair) }
      let(:excluded_line_item) { order.line_items.first }
      let(:other_line_item) { order.line_items.last }

      before do
        rule.preferred_match_policy = 'none'
        rule.categories << category
      end

      context 'when only some products are in an excluded category' do
        before { excluded_line_item.product.categories << category }

        it 'stays eligible, and excludes only those lines' do
          expect(rule).to be_eligible(order)
          expect(rule.excludes?(excluded_line_item)).to be true
          expect(rule).not_to be_actionable(excluded_line_item)
          expect(rule.excludes?(other_line_item)).to be false
          expect(rule).to be_actionable(other_line_item)
        end
      end

      it 'answers from the new categories after they change' do
        expect(rule.excludes?(excluded_line_item)).to be false

        excluded_line_item.product.categories << category2
        rule.update!(category_ids_to_add: [category2.id])

        expect(rule.reload.excludes?(excluded_line_item)).to be true
      end

      it 'excludes products filed in a child of an excluded category' do
        category.children << category2
        excluded_line_item.product.categories << category2

        expect(rule.excludes?(excluded_line_item)).to be true
      end

      context 'when every product is in an excluded category' do
        before { order.products.each { |product| product.categories << category } }

        it { expect(rule).not_to be_eligible(order) }
        it 'sets an error message' do
          rule.eligible?(order)
          expect(rule.eligibility_errors.full_messages.first).
            to eq "This coupon code doesn't apply to the products in your cart."
        end
      end
    end
  end

  describe '#category_ids_to_add=' do
    let(:taxons) { Array.new(3) { Spree::Category.create!(name: "Category #{SecureRandom.hex(3)}") } }

    it 'adds the categories to the rule' do
      rule.category_ids_to_add = taxons.map(&:id)
      rule.save!
      expect(rule.categories).to match_array(taxons)
    end

    it 'removes the categories from the rule' do
      rule.category_ids_to_add = taxons.map(&:id)
      rule.save!
      rule.category_ids_to_add = []
      rule.save!
      expect(rule.categories).to be_empty
    end

    it 'does not remove the categories when nil is passed' do
      rule.category_ids_to_add = taxons.map(&:id)
      rule.save!
      rule.category_ids_to_add = nil
      rule.save!
      expect(rule.categories).to match_array(taxons)
    end
  end

  # A promotion must not discount against a catalog its own store cannot see.
  context 'when given a category from another store' do
    let(:foreign_category) { Spree::Category.create!(name: 'Category 5', store: spree_stores(:other)) }

    it 'rejects the foreign ID' do
      expect { rule.category_ids = [foreign_category.prefixed_id] }.
        to raise_error(ActiveRecord::RecordNotFound)
    end

    # Mass assignment decodes prefixed ids before the setter runs, so the raw
    # id must be checked as well.
    it 'rejects the foreign raw ID' do
      expect { rule.category_ids = [foreign_category.id] }.
        to raise_error(ActiveRecord::RecordNotFound)
    end

    it 'is invalid when built before its promotion is known' do
      built = described_class.new(category_ids: [foreign_category.id])
      built.promotion = promotion

      expect(built).not_to be_valid
    end
  end
end
