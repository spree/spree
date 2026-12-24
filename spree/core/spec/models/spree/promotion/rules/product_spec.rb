require 'spec_helper'

describe Spree::Promotion::Rules::Product, type: :model do
  use_record_fixtures

  let(:rule) { Spree::Promotion::Rules::Product.new(rule_options) }
  let(:rule_options) { {} }

  describe '#eligible?(order)' do
    let(:order) { Spree::Order.new }
    let!(:products) { [spree_products(:shirt), spree_products(:cap), spree_products(:belt)] }
    let(:product1) { products.first }
    let(:product2) { products.second }
    let(:product3) { products.third }

    it 'is eligible if there are no products' do
      allow(rule).to receive_messages(eligible_product_ids: [])
      expect(rule).to be_eligible(order)
    end

    context "with 'any' match policy" do
      let(:rule_options) { super().merge(preferred_match_policy: 'any') }

      it 'is eligible if any of the products is in eligible products' do
        allow(order).to receive_messages(product_ids: [product1.id, product2.id])
        allow(rule).to receive_messages(eligible_product_ids: [product2.id, product3.id])
        expect(rule).to be_eligible(order)
      end

      context 'when none of the products are eligible products' do
        before do
          allow(order).to receive_messages(product_ids: [product1.id])
          allow(rule).to receive_messages(eligible_product_ids: [product2.id, product3.id])
        end

        it { expect(rule).not_to be_eligible(order) }
        it 'sets an error message' do
          rule.eligible?(order)
          expect(rule.eligibility_errors.full_messages.first).
            to eq 'You need to add an applicable product before applying this coupon code.'
        end
      end
    end

    context "with 'all' match policy" do
      let(:rule_options) { super().merge(preferred_match_policy: 'all') }

      it 'is eligible if all of the eligible products are ordered' do
        allow(order).to receive_messages(product_ids: [product3.id, product2.id, product1.id])
        allow(rule).to receive_messages(eligible_product_ids: [product2.id, product3.id])
        expect(rule).to be_eligible(order)
      end

      context 'when any of the eligible products is not ordered' do
        before do
          allow(order).to receive_messages(product_ids: [product1.id, product2.id])
          allow(rule).to receive_messages(eligible_product_ids: [product1.id, product2.id, product3.id])
        end

        it { expect(rule).not_to be_eligible(order) }
        it 'sets an error message' do
          rule.eligible?(order)
          expect(rule.eligibility_errors.full_messages.first).
            to eq "This coupon code can't be applied because you don't have all of the necessary products in your cart."
        end
      end
    end

    context "with 'none' match policy" do
      let(:rule_options) { super().merge(preferred_match_policy: 'none') }

      it "is eligible if none of the order's products are in eligible products" do
        allow(order).to receive_messages(product_ids: [product1.id])
        allow(rule).to receive_messages(eligible_product_ids: [product2.id, product3.id])
        expect(rule).to be_eligible(order)
      end

      it 'stays eligible when the order also holds an excluded product' do
        allow(order).to receive_messages(product_ids: [product1.id, product2.id])
        allow(rule).to receive_messages(eligible_product_ids: [product2.id, product3.id])
        expect(rule).to be_eligible(order)
      end

      it 'is eligible for an empty order' do
        allow(rule).to receive_messages(eligible_product_ids: [product2.id])
        expect(rule).to be_eligible(order)
      end

      context "when all of the order's products are excluded" do
        before do
          allow(order).to receive_messages(product_ids: [product2.id])
          allow(rule).to receive_messages(eligible_product_ids: [product2.id, product3.id])
        end

        it { expect(rule).not_to be_eligible(order) }
        it 'sets an error message' do
          rule.eligible?(order)
          expect(rule.eligibility_errors.full_messages.first).
            to eq "This coupon code doesn't apply to the products in your cart."
        end
      end
    end
  end

  describe '#excludes?' do
    let(:rule_product) { spree_products(:shirt) }
    let(:rule_line_item) do
      Spree::LineItem.new(
        order: spree_orders(:empty),
        quantity: 1,
        price: 10,
        variant: rule_product.default_variant
      )
    end
    let(:other_line_item) do
      Spree::LineItem.new(
        order: spree_orders(:other_empty),
        quantity: 1,
        price: 10,
        variant: spree_products(:cap).default_variant
      )
    end

    before { allow(rule).to receive(:eligible_product_ids).and_return([rule_product.id]) }

    it 'excludes the rule products under the none policy' do
      rule.preferred_match_policy = 'none'

      expect(rule.excludes?(rule_line_item)).to be true
      expect(rule.excludes?(other_line_item)).to be false
    end

    it 'excludes nothing under the any policy' do
      rule.preferred_match_policy = 'any'

      expect(rule.excludes?(rule_line_item)).to be false
    end
  end

  describe '#actionable?' do
    subject do
      rule.actionable?(line_item)
    end

    let(:rule_product) { spree_products(:shirt) }
    let(:other_product) { spree_products(:cap) }
    let(:rule_line_item) do
      Spree::LineItem.new(
        order: spree_orders(:empty),
        quantity: 1,
        price: 10,
        variant: rule_product.default_variant
      )
    end
    let(:other_line_item) do
      Spree::LineItem.new(
        order: spree_orders(:other_empty),
        quantity: 1,
        price: 10,
        variant: other_product.default_variant
      )
    end

    before do
      allow(rule).to receive(:eligible_product_ids).and_return([rule_product.id])
    end

    context "with 'any' match policy" do
      let(:rule_options) { super().merge(preferred_match_policy: 'any') }

      context 'for product in rule' do
        let(:line_item) { rule_line_item }

        it { is_expected.to be_truthy }
      end

      context 'for product not in rule' do
        let(:line_item) { other_line_item }

        it { is_expected.to be_falsey }
      end
    end

    context "with 'all' match policy" do
      let(:rule_options) { super().merge(preferred_match_policy: 'all') }

      context 'for product in rule' do
        let(:line_item) { rule_line_item }

        it { is_expected.to be_truthy }
      end

      context 'for product not in rule' do
        let(:line_item) { other_line_item }

        it { is_expected.to be_falsey }
      end
    end

    context "with 'none' match policy" do
      let(:rule_options) { super().merge(preferred_match_policy: 'none') }

      context 'for product in rule' do
        let(:line_item) { rule_line_item }

        it { is_expected.to be_falsey }
      end

      context 'for product not in rule' do
        let(:line_item) { other_line_item }

        it { is_expected.to be_truthy }
      end
    end
  end

  describe '#add_products' do
    let(:promotion) { Spree::Promotion.create!(name: 'Promo', code: 'CODE-1', starts_at: 1.hour.ago) }
    let(:rule) { Spree::Promotion::Rules::Product.create!(promotion: promotion) }
    let(:products) { [spree_products(:shirt), spree_products(:cap), spree_products(:belt)] }

    it 'adds the products to the rule' do
      rule.product_ids_to_add = products.map(&:id)
      rule.save!
      expect(rule.reload.eligible_product_ids).to match_array(products.map(&:id))
    end

    it 'removes the products from the rule' do
      rule.product_ids_to_add = products.map(&:id)
      rule.save!
      rule.product_ids_to_add = []
      rule.save!
      expect(rule.reload.eligible_product_ids).to be_empty
    end

    it 'does not remove the products when nil is passed' do
      rule.product_ids_to_add = products.map(&:id)
      rule.save!
      rule.product_ids_to_add = nil
      rule.save!
      expect(rule.reload.eligible_product_ids).to match_array(products.map(&:id))
    end

    it 'touches the record to invalidate cache' do
      rule.product_ids_to_add = [products.first.id]
      rule.save!
      original_updated_at = rule.updated_at

      rule.update_column(:updated_at, 1.day.ago)
      rule.product_ids_to_add = [products.second.id]
      rule.save!

      expect(rule.reload.updated_at).to be > original_updated_at
    end
  end

  # Linked products are served back with their admin data, so a product from
  # another store must never be linked.
  context 'when given a product from another store' do
    let(:promotion) { Spree::Promotion.create!(name: 'Promo', code: 'CODE-2', starts_at: 1.hour.ago) }
    let(:foreign_product) do
      Spree::Product.create!(
        name: 'Product 1',
        sku: 'PRODUCT-1',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        store: spree_stores(:other)
      )
    end

    it 'rejects the foreign ID' do
      persisted = described_class.create!(promotion: promotion)

      expect { persisted.product_ids = [foreign_product.id] }.to raise_error(ActiveRecord::RecordNotFound)
      expect { persisted.product_ids = [foreign_product.prefixed_id] }.to raise_error(ActiveRecord::RecordNotFound)
    end

    it 'is invalid when built before its promotion is known' do
      built = described_class.new(product_ids: [foreign_product.id])
      built.promotion = promotion

      expect(built).not_to be_valid
    end

    it "accepts the promotion store's own product" do
      own = Spree::Product.create!(
        name: 'Product 2',
        sku: 'PRODUCT-2',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        store: promotion.store
      )
      persisted = described_class.create!(promotion: promotion)

      persisted.product_ids = [own.prefixed_id]

      expect(persisted.reload.products).to eq([own])
    end
  end
end
