require 'spec_helper'

describe Spree::Promotion, type: :model do
  use_record_fixtures

  let(:new_record) { Spree::Promotion.new(name: 'Spring sale', kind: 'automatic') }

  it_behaves_like 'metadata'
  it_behaves_like 'lifecycle events'

  let(:store) { @default_store }
  let(:promotion) { Spree::Promotion.create!(name: 'Promo', code: 'CODE-1', starts_at: 1.hour.ago, kind: :automatic) }

  def item_level_promotion(amount:, **attributes)
    promotion_with(Spree::Promotion::Actions::CreateItemAdjustments, amount, attributes)
  end

  def order_level_promotion(amount: 10, **attributes)
    promotion_with(Spree::Promotion::Actions::CreateAdjustment, amount, attributes)
  end

  def promotion_with(action_class, amount, attributes)
    Spree::Promotion.create!(name: 'Promo', code: 'CODE-30', starts_at: 1.hour.ago, **attributes).tap do |promotion|
      action_class.create!(promotion: promotion, calculator: Spree::Calculator::FlatRate.new(preferred_amount: amount))
    end
  end

  describe 'Validations' do
    let!(:valid_promotion) { Spree::Promotion.new(code: 'CODE-2', starts_at: 1.hour.ago, name: 'A promotion', kind: :automatic) }

    it 'can create multiple promos with the same code' do
      Spree::Promotion.create!(name: 'Promo', starts_at: 1.hour.ago, code: 'ABC')
      valid_promotion.code = 'ABC'
      expect(valid_promotion).to be_valid
    end

    describe 'expires_at_must_be_later_than_starts_at' do
      before do
        valid_promotion.starts_at = Date.today
      end

      context 'starts_at is a date earlier than expires_at' do
        before { valid_promotion.expires_at = 5.days.from_now }

        it 'is valid' do
          expect(valid_promotion).to be_valid
        end
      end

      context 'starts_at is a date earlier than expires_at' do
        before { valid_promotion.expires_at = 5.days.ago }

        context 'is not valid' do
          before { valid_promotion.valid? }

          it { expect(valid_promotion).not_to be_valid }
          it { expect(valid_promotion.errors[:expires_at]).to include(I18n.t(:invalid_date_range, scope: 'activerecord.errors.models.spree/promotion.attributes.expires_at')) }
        end
      end

      context 'starts_at and expires_at are nil' do
        before do
          valid_promotion.expires_at = nil
          valid_promotion.starts_at = nil
        end

        it 'is valid' do
          expect(valid_promotion).to be_valid
        end
      end
    end
  end

  describe 'Callbacks' do
    describe '#set_usage_limit_to_nil' do
      let(:promotion) do
        Spree::Promotion.create!(
          name: 'Promo',
          code: 'CODE-4',
          starts_at: 1.hour.ago,
          kind: :coupon_code,
          usage_limit: 100
        )
      end

      context 'when promo has one code for all customers' do
        it 'does not change usage_limit' do
          promotion.multi_codes = false

          expect{ promotion.save }.not_to change{ promotion.usage_limit }
        end
      end

      context 'when promo has unique codes' do
        it 'sets usage_limit to nil' do
          promotion.multi_codes = true

          expect{ promotion.save }.to change{ promotion.usage_limit }.from(100).to(nil)
        end
      end
    end

    describe '#remove_coupons' do
      let!(:promotion) do
        Spree::Promotion.create!(
          name: 'Promo',
          code: 'CODE-5',
          starts_at: 1.hour.ago,
          kind: :coupon_code,
          multi_codes: true,
          number_of_codes: 1
        )
      end

      it 'removes the coupons' do
        expect { promotion.update!(kind: :automatic) }.to change { promotion.coupon_codes.count }.from(1).to(0)
      end
    end
  end

  describe 'scopes' do
    describe '.coupons' do
      subject { described_class.coupons }

      let!(:promotion_without_code) { Spree::Promotion.create!(starts_at: 1.hour.ago, name: 'test', code: nil, kind: :automatic) }
      let!(:promotion_with_code) { Spree::Promotion.create!(starts_at: 1.hour.ago, name: 'test1', code: 'code') }

      it 'is expected to not include promotion without code' do
        expect(subject).not_to include(promotion_without_code)
      end

      it 'is expected to include promotion with code' do
        expect(subject).to include(promotion_with_code)
      end
    end

    describe '.applied' do
      subject { described_class.applied }

      let!(:promotion_not_applied) do
        Spree::Promotion.create!(
          code: 'CODE-8',
          starts_at: 1.hour.ago,
          name: 'test',
          kind: :automatic
        )
      end
      let(:order) { spree_orders(:empty) }
      let!(:promotion_applied) do
        promotion = Spree::Promotion.create!(code: 'CODE-9', starts_at: 1.hour.ago, name: 'test1', kind: :automatic)
        promotion.orders << order
        promotion
      end

      it 'is expected to not include promotion not applied' do
        expect(subject).not_to include(promotion_not_applied)
      end

      it 'is expected to include promotion applied' do
        expect(subject).to include(promotion_applied)
      end
    end

    describe '.advertised' do
      subject { described_class.advertised }

      let!(:promotion_not_advertised) do
        Spree::Promotion.create!(
          code: 'CODE-10',
          starts_at: 1.hour.ago,
          name: 'test',
          advertise: false,
          kind: :automatic
        )
      end
      let!(:promotion_advertised) do
        Spree::Promotion.create!(
          code: 'CODE-11',
          starts_at: 1.hour.ago,
          name: 'test1',
          advertise: true,
          kind: :automatic
        )
      end

      it 'is expected to not include promotion not advertised' do
        expect(subject).not_to include(promotion_not_advertised)
      end

      it 'is expected to include promotion advertised' do
        expect(subject).to include(promotion_advertised)
      end
    end
  end

  describe 'Ransack' do
    # `name` backs the admin global search's `name_or_code_cont` predicate.
    it 'allows filtering by name' do
      summer = Spree::Promotion.create!(starts_at: 1.hour.ago, name: 'Summer Sale', code: 'SUMMER10')
      winter = Spree::Promotion.create!(starts_at: 1.hour.ago, name: 'Winter Sale', code: 'WINTER20')

      result = described_class.ransack('name_or_code_cont' => 'summer').result

      expect(result).to include(summer)
      expect(result).not_to include(winter)
    end
  end

  describe '#destroy' do
    let(:promotion) { Spree::Promotion.create!(code: 'CODE-14', starts_at: 1.hour.ago, name: 'delete me', kind: :automatic) }

    before do
      promotion.actions << Spree::Promotion::Actions::CreateAdjustment.new
      promotion.rules << Spree::Promotion::Rules::FirstOrder.new
      promotion.save!
    end

    context 'if promotion was already used' do
      it 'does not destroy the promotion' do
        promotion.orders << spree_orders(:empty)
        promotion.destroy

        expect(promotion.reload.errors).to be_present
        expect(promotion.errors.full_messages).to eq [I18n.t('spree.promotion_already_used')]
      end
    end
  end

  describe '#save' do
    let(:promotion) { Spree::Promotion.create!(code: 'CODE-15', starts_at: 1.hour.ago, name: 'delete me', kind: :automatic) }

    before do
      promotion.actions << Spree::Promotion::Actions::CreateAdjustment.new
      promotion.rules << Spree::Promotion::Rules::FirstOrder.new
      promotion.save!
    end

    it 'deeply autosaves records and preferences' do
      promotion.actions[0].calculator.preferred_flat_percent = 10
      promotion.save!
      expect(Spree::Calculator.find(promotion.actions[0].calculator.id).preferred_flat_percent).to eq(10)
    end

    it 'allows to change promotion type from automatic to single discount code' do
      promotion.kind = :coupon_code
      promotion.code = 'abc'
      promotion.multi_codes = false

      promotion.save!

      expect(promotion.kind).to eq 'coupon_code'
      expect(promotion.code).to eq 'abc'
      expect(promotion.multi_codes).to eq false
    end

    it 'allows to change promotion type from automatic to multiple discount codes' do
      promotion.kind = :coupon_code
      promotion.multi_codes = true
      promotion.number_of_codes = 10

      promotion.save!

      expect(promotion.kind).to eq 'coupon_code'
      expect(promotion.multi_codes).to eq true
      expect(promotion.number_of_codes).to eq 10
    end

    it 'allows to change promotion type from single discount code to automatic' do
      promotion = Spree::Promotion.create!(
        name: 'Promo',
        starts_at: 1.hour.ago,
        code: 'ABC',
        multi_codes: false,
        kind: :coupon_code
      )

      promotion.kind = :automatic
      promotion.save!

      expect(promotion.reload.kind).to eq 'automatic'
    end

    it 'allows to change promotion type from multiple discount codes to automatic' do
      promotion = Spree::Promotion.create!(
        name: 'Promo',
        code: 'CODE-17',
        starts_at: 1.hour.ago,
        multi_codes: true,
        number_of_codes: 10,
        kind: :coupon_code
      )

      promotion.kind = :automatic
      promotion.save!

      expect(promotion.reload.kind).to eq 'automatic'
    end
  end

  describe '#activate' do
    let(:action1) { Spree::Promotion::Actions::CreateAdjustment.create!(promotion: promotion) }
    let(:action2) { Spree::Promotion::Actions::CreateAdjustment.create!(promotion: promotion) }
    let(:user) { spree_customers(:jane) }
    let(:order) { spree_orders(:empty).tap { |order| order.update!(customer: user) } }
    let(:payload) { { order: order, user: user } }

    before do
      allow(action1).to receive_messages perform: true
      allow(action2).to receive_messages perform: true
      allow(promotion).to receive(:actions).and_return([action1, action2])

      promotion.created_at = 2.days.ago
    end

    it 'checks path if present' do
      promotion.path = 'content/cvv'
      payload[:path] = 'content/cvv'
      expect(action1).to receive(:perform).with(payload)
      expect(action2).to receive(:perform).with(payload)
      promotion.activate(payload)
    end

    it 'does not perform actions against a completed order' do
      expect(action1).not_to receive(:perform).with(payload)

      order.completed_at = Time.current
      promotion.activate(payload)
    end

    it 'does activate if newer then order' do
      expect(action1).to receive(:perform).with(payload)
      promotion.created_at = Time.current + 2
      expect(promotion.activate(payload)).to be true
    end

    context 'when activated' do
      it 'assigns the order' do
        expect(promotion.orders).to be_empty
        expect(promotion.activate(payload)).to be true
        expect(promotion.orders.first).to eql order
      end
    end

    context 'when not activated' do
      before { order.completed_at = Time.current }

      it "doesn't assign the order" do
        expect(promotion.orders).to be_empty
        expect(promotion.activate(payload)).to be_falsey
        expect(promotion.orders).to be_empty
      end
    end
  end

  context '#usage_limit_exceeded' do
    let(:promotable) { double('Promotable') }

    it 'does not have its usage limit exceeded with no usage limit' do
      promotion.usage_limit = 0
      expect(promotion.usage_limit_exceeded?(promotable)).to be false
    end

    it 'has its usage limit exceeded' do
      promotion.usage_limit = 2
      allow(promotion).to receive_messages(adjusted_credits_count: 2)
      expect(promotion.usage_limit_exceeded?(promotable)).to be true

      allow(promotion).to receive_messages(adjusted_credits_count: 3)
      expect(promotion.usage_limit_exceeded?(promotable)).to be true
    end
  end

  context '#expired' do
    it 'is not exipired' do
      expect(promotion).not_to be_expired
    end

    it "is expired if it hasn't started yet" do
      promotion.starts_at = Time.current + 1.day
      expect(promotion).to be_expired
    end

    it 'is expired if it has already ended' do
      promotion.expires_at = Time.current - 1.day
      expect(promotion).to be_expired
    end

    it 'is not expired if it has started already' do
      promotion.starts_at = Time.current - 1.day
      expect(promotion).not_to be_expired
    end

    it 'is not expired if it has not ended yet' do
      promotion.expires_at = Time.current + 1.day
      expect(promotion).not_to be_expired
    end

    it 'is not expired if current time is within starts_at and expires_at range' do
      promotion.starts_at  = Time.current - 1.day
      promotion.expires_at = Time.current + 1.day
      expect(promotion).not_to be_expired
    end
  end

  context '#credits_count' do
    let!(:promotion) { Spree::Promotion.create!(starts_at: 1.hour.ago, name: 'Foo', code: 'XXX') }

    let!(:action) do
      calculator = Spree::Calculator::FlatRate.new
      action = Spree::Promotion::Actions::CreateAdjustment.create(promotion: promotion, calculator: calculator)
      promotion.actions << action
      action
    end

    let(:order) { spree_orders(:placed) }

    let!(:discount) do
      Spree::Discount.create!(
        order: order,
        line_item: order.line_items.first,
        promotion_action: action,
        promotion: promotion,
        kind: 'promotion',
        amount: -10,
        label: 'Promotional discount'
      )
    end

    it 'counts applied discounts' do
      expect(promotion.credits_count).to eq(1)
    end

    it 'does not count manual discounts' do
      discount.update!(kind: 'manual', promotion_action: nil, promotion: nil)
      expect(promotion.credits_count).to eq(0)
    end

    it 'does not count a staff draft that has not been placed' do
      order.update_columns(status: 'draft', completed_at: nil, cart_id: nil)

      expect(promotion.credits_count).to eq(0)
    end

    it 'counts a draft a checkout created and is still completing' do
      order.update_columns(status: 'draft', completed_at: nil, cart_id: spree_carts(:empty).id)

      expect(promotion.credits_count).to eq(1)
    end

    it 'counts a placed order that was canceled afterwards' do
      order.update_columns(status: 'canceled', canceled_at: Time.current)

      expect(promotion.credits_count).to eq(1)
    end

    # Regression test for #11879
    context 'with multiple actions on the same order' do
      let!(:second_action) do
        calculator = Spree::Calculator::FlatRate.new
        action = Spree::Promotion::Actions::CreateAdjustment.create(promotion: promotion, calculator: calculator)
        promotion.actions << action
        action
      end

      before do
        Spree::Discount.create!(
          order: order,
          line_item: order.line_items.first,
          promotion_action: second_action,
          promotion: promotion,
          kind: 'promotion',
          amount: -5,
          label: 'Second promotional discount'
        )
      end

      it 'counts unique orders, not individual discounts' do
        expect(promotion.credits_count).to eq(1)
      end
    end

    # Regression test for #11879
    context 'with the same action applied to multiple orders' do
      let!(:second_order) { spree_orders(:draft) }

      before do
        Spree::Discount.create!(
          order: second_order,
          line_item: second_order.line_items.first,
          promotion_action: action,
          promotion: promotion,
          kind: 'promotion',
          amount: -10,
          label: 'Promotional discount'
        )
      end

      it 'counts each order separately' do
        second_order.update_columns(status: 'placed', completed_at: Time.current)

        expect(promotion.credits_count).to eq(2)
      end
    end
  end

  describe '#adjusted_credits_count' do
    let(:order) { spree_orders(:placed) }
    let(:line_item) { order.line_items.first }
    let(:promotion) { Spree::Promotion.create!(starts_at: 1.hour.ago, name: 'promo', code: '10off') }
    let(:order_action) do
      action = Spree::Promotion::Actions::CreateAdjustment.create(calculator: Spree::Calculator::FlatPercentItemTotal.new)
      promotion.actions << action
      action
    end
    let(:item_action) do
      action = Spree::Promotion::Actions::CreateItemAdjustments.create(calculator: Spree::Calculator::FlatPercentItemTotal.new)
      promotion.actions << action
      action
    end
    let(:order_discount) do
      Spree::Discount.create!(
        order: order,
        line_item: line_item,
        promotion_action: order_action,
        promotion: promotion,
        kind: 'promotion',
        amount: -10,
        label: 'Promotional discount'
      )
    end
    let(:item_discount) do
      Spree::Discount.create!(
        order: order,
        line_item: line_item,
        promotion_action: item_action,
        promotion: promotion,
        kind: 'promotion',
        amount: -10,
        label: 'Promotional discount'
      )
    end

    it 'does not count the current order against its own limit (order-level action)' do
      expect(order_discount.order).to eq(order)
      expect(promotion.credits_count).to eq(1)
      expect(promotion.adjusted_credits_count(order)).to eq(0)
    end

    it 'does not count the current order against its own limit (item-level action)' do
      expect(item_discount.line_item).to eq(line_item)
      expect(promotion.credits_count).to eq(1)
      expect(promotion.adjusted_credits_count(order)).to eq(0)
    end

    context 'across carts and orders' do
      let(:promotion) { item_level_promotion(amount: 10, usage_limit: 1) }
      let(:action) { promotion.promotion_actions.first }
      let!(:consuming_order) { spree_orders(:other_placed) }

      before do
        Spree::Discount.create!(
          label: 'Discount',
          order: consuming_order,
          line_item: consuming_order.line_items.first,
          promotion: promotion,
          promotion_action: action,
          kind: 'promotion',
          amount: -1
        )
      end

      it 'counts only order-side credits — carts never consume usage' do
        cart = spree_carts(:filled)
        Spree::Discount.create!(
          label: 'Discount',
          order: nil,
          cart: cart,
          line_item: cart.line_items.first,
          promotion: promotion,
          promotion_action: action,
          kind: 'promotion',
          amount: -1
        )

        expect(promotion.credits_count).to eq(1)
        expect(promotion.usage_limit_exceeded?(cart)).to be true
      end

      it 'does not subtract another order credit on a cart/line-item id collision' do
        # A cart whose id collides with the consuming order's line item id used
        # to fall into the LineItem branch and subtract that order's credit,
        # letting the cart bypass the usage limit.
        cart = spree_carts(:filled)
        cart.update_columns(id: consuming_order.line_items.first.id) if Spree::Cart.where(id: consuming_order.line_items.first.id).none?

        expect(promotion.adjusted_credits_count(Spree::Cart.find(cart.reload.id))).to eq(1)
      end

      it 'subtracts the order own credit when checking that order' do
        expect(promotion.adjusted_credits_count(consuming_order)).to eq(0)
      end

      context 'when a staff draft holds the code' do
        let!(:staff_draft) { spree_orders(:draft) }

        before do
          Spree::Discount.create!(
            label: 'Discount',
            order: staff_draft,
            line_item: staff_draft.line_items.first,
            promotion: promotion,
            promotion_action: action,
            kind: 'promotion',
            amount: -1
          )
        end

        it 'leaves the code to a cart while the draft is unplaced' do
          consuming_order.discounts.delete_all
          cart = spree_carts(:filled)

          expect(promotion.credits_count).to eq(0)
          expect(promotion.usage_limit_exceeded?(cart)).to be false
        end

        it 'counts only other placed orders when the draft itself is checked' do
          expect(promotion.adjusted_credits_count(staff_draft)).to eq(1)
          expect(promotion.usage_limit_exceeded?(staff_draft)).to be true
        end

        it 'counts the draft once it is placed' do
          consuming_order.discounts.delete_all
          staff_draft.update_columns(status: 'placed', completed_at: Time.current)
          cart = spree_carts(:filled)

          expect(promotion.usage_limit_exceeded?(cart)).to be true
          expect(promotion.adjusted_credits_count(staff_draft)).to eq(0)
        end
      end
    end
  end

  context '#products' do
    let(:product) { spree_products(:shirt) }
    let(:promotion) { Spree::Promotion.create!(name: 'Promo', code: 'CODE-20', starts_at: 1.hour.ago, kind: :automatic) }

    context 'when it has product rules with products associated' do
      let(:promotion_rule) { Spree::Promotion::Rules::Product.create!(promotion: promotion) }

      before do
        promotion.promotion_rules << promotion_rule
        product.product_promotion_rules.create(promotion_rule_id: promotion_rule.id)
      end

      it 'has products' do
        expect(promotion.reload.products.size).to eq(1)
      end
    end

    context "when there's no product rule associated" do
      it 'does not have products but still return an empty array' do
        expect(promotion.products).to be_blank
      end
    end
  end

  context '#eligible?' do
    subject { promotion.eligible?(promotable) }

    let(:promotable) { spree_orders(:empty) }

    context 'when promotion is expired' do
      before { promotion.expires_at = Time.current - 10.days }

      it { is_expected.to be false }
    end

    context 'when promotable is a Spree::LineItem' do
      let(:promotable) { spree_line_items(:unpacked) }
      let(:product) { promotable.product }

      before do
        product[:promotionable] = promotionable
      end

      context 'and product is promotionable' do
        let(:promotionable) { true }

        it { is_expected.to be true }
      end

      context 'and product is not promotionable' do
        let(:promotionable) { false }

        it { is_expected.to be false }
      end
    end

    context 'when promotable is a Spree::Order' do
      let(:promotable) { spree_orders(:other_empty) }

      context 'and it is empty' do
        it { is_expected.to be true }
      end

      context 'and it contains items' do
        let!(:line_item) { Spree::LineItem.create!(variant: spree_variants(:shirt), quantity: 1, price: 10, order: promotable) }

        context 'and the items are all non-promotionable' do
          before do
            line_item.product.update_column(:promotionable, false)
          end

          it { is_expected.to be false }
        end

        context 'and at least one item is promotionable' do
          it { is_expected.to be true }
        end
      end
    end
  end

  context '#eligible_rules' do
    let(:promotable) { double('Promotable') }

    context 'when there are no rules' do
      it 'returns true' do
        expect(promotion.eligible_rules(promotable)).to eq []
      end
    end

    context 'when there are no aplicable rules' do
      let!(:promotion_rule) { Spree::PromotionRule.create!(promotion: promotion) }

      before do
        allow(promotion_rule).to receive_messages eligible?: true, applicable?: false
        allow(promotion.promotion_rules).to receive(:for).and_return([])
      end

      it 'returns true' do
        expect(promotion.eligible_rules(promotable)).to eq []
      end
    end

    context "with 'all' match policy" do
      # Two distinct STI subclasses — uniqueness scopes on `(promotion_id, type)`,
      # so re-using the abstract base would fail validation for the second row.
      let(:promo1) { Spree::Promotion::Rules::FirstOrder.create!(promotion: promotion) }
      let(:promo2) { Spree::Promotion::Rules::OneUsePerUser.create!(promotion: promotion) }

      before { promotion.match_policy = 'all' }

      context 'when all rules are eligible' do
        before do
          allow(promo1).to receive_messages(eligible?: true, applicable?: true)
          allow(promo2).to receive_messages(eligible?: true, applicable?: true)

          promotion.promotion_rules = [promo1, promo2]
          allow(promotion.promotion_rules).to receive(:for).and_return(promotion.promotion_rules)
        end

        it 'returns the eligible rules' do
          expect(promotion.eligible_rules(promotable)).to eq [promo1, promo2]
        end
        it 'does set anything to eligiblity errors' do
          promotion.eligible_rules(promotable)
          expect(promotion.eligibility_errors).to be_nil
        end
      end

      context 'when any of the rules is not eligible' do
        let(:errors) { double(ActiveModel::Errors, empty?: false) }

        before do
          allow(promo1).to receive_messages(eligible?: true, applicable?: true, eligibility_errors: nil)
          allow(promo2).to receive_messages(eligible?: false, applicable?: true, eligibility_errors: errors)

          promotion.promotion_rules = [promo1, promo2]
          allow(promotion.promotion_rules).to receive(:for).and_return(promotion.promotion_rules)
        end

        it 'returns nil' do
          expect(promotion.eligible_rules(promotable)).to be_nil
        end
        it 'sets eligibility errors to the first non-nil one' do
          promotion.eligible_rules(promotable)
          expect(promotion.eligibility_errors).to eq errors
        end
      end
    end

    context "with 'any' match policy" do
      let(:promotion) do
        Spree::Promotion.create!(
          code: 'CODE-21',
          starts_at: 1.hour.ago,
          name: 'Promo',
          match_policy: 'any',
          kind: :automatic
        )
      end
      let(:promotable) { double('Promotable') }

      it 'has eligible rules if any of the rules are eligible' do
        allow_any_instance_of(Spree::PromotionRule).to receive_messages(applicable?: true)
        true_rule = Spree::PromotionRule.create!(promotion: promotion)
        allow(true_rule).to receive_messages(eligible?: true)
        allow(promotion).to receive_messages(rules: [true_rule])
        allow(promotion).to receive_message_chain(:rules, :for).and_return([true_rule])
        expect(promotion.eligible_rules(promotable)).to eq [true_rule]
      end

      context 'when none of the rules are eligible' do
        let(:promo) { Spree::PromotionRule.create!(promotion: promotion) }
        let(:errors) { double ActiveModel::Errors, empty?: false }

        before do
          allow(promo).to receive_messages(eligible?: false, applicable?: true, eligibility_errors: errors)

          promotion.promotion_rules = [promo]
          allow(promotion.promotion_rules).to receive(:for).and_return(promotion.promotion_rules)
        end

        it 'returns nil' do
          expect(promotion.eligible_rules(promotable)).to be_nil
        end
        it 'sets eligibility errors to the first non-nil one' do
          promotion.eligible_rules(promotable)
          expect(promotion.eligibility_errors).to eq errors
        end
      end
    end
  end

  describe '#line_item_actionable?' do
    subject { promotion.line_item_actionable?(order, line_item) }

    let(:order) { double Spree::Order }
    let(:line_item) { double Spree::LineItem, product: double(Spree::Product, discountable?: true) }
    let(:true_rule) { double Spree::PromotionRule, eligible?: true, applicable?: true, actionable?: true, excludes?: false, exclusion?: false }
    let(:false_rule) { double Spree::PromotionRule, eligible?: true, applicable?: true, actionable?: false, excludes?: false, exclusion?: false }
    let(:rules) { [] }

    before do
      allow(promotion).to receive(:rules) { rules }
      allow(rules).to receive(:for) { rules }
    end

    context 'when the order is eligible for promotion' do
      context 'when there are no rules' do
        it { is_expected.to be true }
      end

      context 'when there are rules' do
        context 'when the match policy is all' do
          before { promotion.match_policy = 'all' }

          context 'when all rules allow action on the line item' do
            let(:rules) { [true_rule] }

            it { is_expected.to be true }
          end

          context 'when at least one rule does not allow action on the line item' do
            let(:rules) { [true_rule, false_rule] }

            it { is_expected.not_to be true }
          end
        end

        context 'when the match policy is any' do
          before { promotion.match_policy = 'any' }

          context 'when at least one rule allows action on the line item' do
            let(:rules) { [true_rule, false_rule] }

            it { is_expected.to be true }
          end

          context 'when no rules allow action on the line item' do
            let(:rules) { [false_rule] }

            it { is_expected.not_to be true }
          end
        end
      end
    end

    context 'when a rule excludes the line item' do
      let(:excluding_rule) { double Spree::PromotionRule, eligible?: true, applicable?: true, actionable?: false, excludes?: true, exclusion?: true }
      let(:rules) { [true_rule, excluding_rule] }

      before { allow(promotion).to receive(:match_policy).and_return('any') }

      it { is_expected.to be false }
    end

    context 'when the order is not eligible for the promotion' do
      before { promotion.starts_at = Time.current + 2.days }

      it { is_expected.not_to be true }
    end
  end

  # regression for #4059
  # admin form posts the code and path as empty string
  describe 'normalize blank values for code & path' do
    it 'will save blank value as nil value instead' do
      promotion = Spree::Promotion.create!(starts_at: 1.hour.ago, name: 'A promotion', code: '', path: '', kind: :automatic)
      expect(promotion.code).to be_nil
      expect(promotion.path).to be_nil
    end
  end

  # Regression test for #4081
  describe '#with_coupon_code' do
    context 'and code stored in uppercase' do
      let!(:promotion) { order_level_promotion(code: 'MY-COUPON-123') }

      it 'finds the code with lowercase' do
        expect(described_class.with_coupon_code('my-coupon-123')).to eql promotion
      end
    end

    context 'when promotion has no actions' do
      let!(:promotion_without_actions) { Spree::Promotion.create!(name: 'Promo', starts_at: 1.hour.ago, code: 'MY-COUPON-123') }
      let!(:promotion_with_actions) { order_level_promotion(code: 'MY-COUPON-123') }

      it 'then returns the one with an action' do
        expect(described_class.with_coupon_code('MY-COUPON-123')).to eq(promotion_with_actions)
      end

      it 'return the last one created' do
        promotion_with_actions_2 = order_level_promotion(code: 'MY-COUPON-123')
        expect(described_class.with_coupon_code('MY-COUPON-123')).to eq(promotion_with_actions_2)
      end
    end

    context 'coupon from coupon code batch' do
      let(:coupon_code) { promotion.coupon_codes.first }
      let(:promotion) { order_level_promotion(code: nil, multi_codes: true, number_of_codes: 1) }

      it 'finds the code with lowercase' do
        expect(described_class.with_coupon_code(coupon_code.code.downcase)).to eql promotion
      end

      it 'finds the code with uppercase' do
        expect(described_class.with_coupon_code(coupon_code.code.upcase)).to eql promotion
      end
    end
  end

  describe '.lock_redemptions_for' do
    def discounted_by(promotion)
      spree_orders(:draft).tap { |order| order.update!(customer: spree_customers(:jane)) }.tap do |order|
        promotion.activate(order: order)
        order.recalculate_totals!
        expect(order.discounts.promotion.pluck(:promotion_id)).to eq([promotion.id])
      end
    end

    it 'returns a promotion with a usage limit' do
      promotion = order_level_promotion(kind: :automatic, usage_limit: 5)
      expect(described_class.lock_redemptions_for(discounted_by(promotion))).to eq([promotion.id])
    end

    it 'returns a promotion allowing one redemption per customer' do
      promotion = order_level_promotion(kind: :automatic)
      promotion.rules << Spree::Promotion::Rules::OneUsePerUser.new
      expect(described_class.lock_redemptions_for(discounted_by(promotion))).to eq([promotion.id])
    end

    it "also returns the store's running automatic limited promotions, which a recalculation may bring in" do
      order = spree_orders(:other_draft).tap { |order| order.update!(customer: spree_customers(:sam)) }
      running = order_level_promotion(kind: :automatic, usage_limit: 5, store: order.store)
      order_level_promotion(kind: :automatic, usage_limit: 5, store: order.store, expires_at: 1.day.ago, starts_at: 2.days.ago)

      expect(described_class.lock_redemptions_for(order)).to eq([running.id])
    end

    it 'also returns a limited promotion the order holds while a better one discounts it' do
      winning = order_level_promotion(kind: :coupon_code, usage_limit: 5, amount: 3)
      beaten = order_level_promotion(kind: :coupon_code, usage_limit: 5, amount: 2)
      order = discounted_by(winning)
      beaten.activate(order: order)
      order.recalculate_totals!
      expect(order.discounts.promotion.pluck(:promotion_id).uniq).to eq([winning.id])

      expect(described_class.lock_redemptions_for(order)).to eq([winning.id, beaten.id])
    end

    it 'leaves out a promotion nothing rations' do
      promotion = order_level_promotion(kind: :automatic)
      expect(described_class.lock_redemptions_for(discounted_by(promotion))).to be_empty
    end
  end

  describe '#redemption_limit_reached?' do
    let(:customer) { spree_customers(:jane) }
    let(:order) { spree_orders(:draft).tap { |order| order.update!(customer: customer) } }
    let(:promotion) { order_level_promotion(kind: :automatic, match_policy: match_policy) }

    before do
      spree_orders(:placed).update!(customer: customer)
      promotion.rules << Spree::Promotion::Rules::FirstOrder.new
      promotion.rules << Spree::Promotion::Rules::ItemTotal.new(preferred_amount_min: 0, preferred_operator_min: 'gte')
    end

    context 'when every rule must hold' do
      let(:match_policy) { 'all' }

      it 'refuses a returning customer' do
        expect(promotion.redemption_limit_reached?(order)).to be true
      end
    end

    context 'when any rule may hold' do
      let(:match_policy) { 'any' }

      it 'accepts a returning customer another rule qualifies' do
        expect(promotion.redemption_limit_reached?(order)).to be false
      end
    end
  end

  describe '#used_by?' do
    subject { promotion.used_by? user, [excluded_order] }

    let(:promotion) { order_level_promotion(kind: :automatic) }
    let(:user) { spree_customers(:jane) }
    let(:order) { spree_orders(:draft).tap { |order| order.update!(customer: user) } }
    let(:excluded_order) { spree_orders(:other_draft).tap { |order| order.update!(customer: user) } }

    before do
      order.customer_id = user.id
      order.save!
    end

    context 'when the user has used this promo' do
      before do
        promotion.activate(order: order)
        order.recalculate_totals!
        order.completed_at = Time.current
        order.save!
      end

      context 'when the order is complete' do
        it { is_expected.to be true }

        context 'when the promotion discount was removed' do
          before do
            order.discounts.destroy_all
          end

          it { is_expected.to be false }
        end

        context 'when the only matching order is the excluded order' do
          let(:excluded_order) { order }

          it { is_expected.to be false }
        end
      end

      context 'when the order is not complete' do
        let(:order) { spree_orders(:empty).tap { |order| order.update!(customer: user) } }

        it { is_expected.to be false }
      end

      context 'when the order is a checkout still being completed' do
        before do
          order.update_columns(cart_id: Spree::Cart.create!(
            currency: 'USD',
            store: order.store
          ).id, status: 'draft', completed_at: nil)
        end

        it 'counts it only for a caller that includes checkouts' do
          expect(promotion.used_by?(user, [])).to be false
          expect(promotion.used_by?(user, [], including_checkouts: true)).to be true
        end
      end
    end

    context 'when the user has not used this promo' do
      it { is_expected.to be false }
    end
  end

  describe 'adding items to the cart' do
    let(:order) { spree_orders(:empty) }
    let(:line_item) { Spree::LineItem.create!(variant: spree_variants(:shirt), quantity: 1, price: 10, order: order) }
    let(:promo) { item_level_promotion(amount: 5, code: 'promo') }
    let(:variant) { spree_variants(:large_mug) }

    it 'updates the promotions for new line items' do
      expect(line_item.discounts).to be_empty
      expect(order.adjustment_total).to eq 0

      promo.activate(order: order)
      order.recalculate_totals!

      line_item.reload
      expect(line_item.discounts.size).to eq(1)
      expect(order.adjustment_total).to eq(-5)

      other_line_item = Spree::Orders::AddItem.call(order: order, variant: variant, options: { currency: order.currency }).value

      expect(other_line_item).not_to eq line_item
      expect(other_line_item.discounts.size).to eq(1)
      expect(order.adjustment_total).to eq(-10)
    end
  end

  # this is a legacy method
  describe '#generate_code' do
    let(:promotion) { Spree::Promotion.create!(name: 'Promo', starts_at: 1.hour.ago, code: 'spree123') }

    context 'with generate_code' do
      it 'has a generated code' do
        promotion.generate_code = true
        expect(promotion.code).not_to eq 'spree123'
      end
    end
  end

  describe '#generate_coupon_codes' do
    let(:promotion) do
      Spree::Promotion.create!(
        name: 'Promo',
        starts_at: 1.hour.ago,
        code: nil,
        multi_codes: true,
        number_of_codes: 1
      )
    end

    it 'has a generated code' do
      expect(promotion.coupon_codes.count).to eq 1
    end

    it 'generates new codes when number_of_codes is changed' do
      promotion.update(number_of_codes: 2)
      expect(promotion.coupon_codes.count).to eq 2
    end

    context 'with prefix' do
      let(:promotion) do
        Spree::Promotion.create!(
          name: 'Promo',
          starts_at: 1.hour.ago,
          code: nil,
          multi_codes: true,
          number_of_codes: 1,
          code_prefix: 'ABC'
        )
      end

      it 'has a generated code with prefix' do
        expect(promotion.coupon_codes.first.display_code).to start_with('ABC')
      end
    end

    context 'when number of codes is greater than the web limit', :job do
      let(:promotion) do
        Spree::Promotion.create!(
          name: 'Promo',
          starts_at: 1.hour.ago,
          code: nil,
          multi_codes: true,
          number_of_codes: 10
        )
      end

      it 'generates the codes in a background job' do
        expect {
          promotion.update(number_of_codes: 501)
        }.to enqueue_job(Spree::CouponCodes::BulkGenerateJob).with(promotion.id, 501 - promotion.coupon_codes.count)
      end
    end
  end

  describe '#rules=' do
    let(:promotion) { Spree::Promotion.create!(name: 'Promo', code: 'CODE-28', starts_at: 1.hour.ago) }
    let(:product) { spree_products(:shirt) }
    let(:other_product) { spree_products(:cap) }
    let(:category) { Spree::Category.create!(name: 'Category 1') }

    it 'builds a rule from a {type, preferences} hash' do
      promotion.rules = [{ type: 'item_total', preferences: { amount_min: '50' } }]
      promotion.reload

      expect(promotion.rules.size).to eq(1)
      expect(promotion.rules.first).to be_a(Spree::Promotion::Rules::ItemTotal)
      expect(promotion.rules.first.preferred_amount_min).to eq(50)
    end

    it 'updates an existing rule when matched by id' do
      existing = promotion.rules.create!(type: 'Spree::Promotion::Rules::ItemTotal', preferences: { amount_min: 10 })

      promotion.rules = [{ id: existing.id, type: 'item_total', preferences: { amount_min: '99' } }]
      promotion.reload

      expect(promotion.rules.size).to eq(1)
      expect(promotion.rules.first.id).to eq(existing.id)
      expect(promotion.rules.first.preferred_amount_min).to eq(99)
    end

    it 'destroys rules omitted from the payload' do
      kept = promotion.rules.create!(type: 'Spree::Promotion::Rules::ItemTotal', preferences: { amount_min: 10 })
      removed = promotion.rules.create!(type: 'Spree::Promotion::Rules::FirstOrder')

      promotion.rules = [{ id: kept.id, type: 'item_total' }]
      promotion.reload

      expect(promotion.rules.pluck(:id)).to eq([kept.id])
      expect(Spree::PromotionRule.find_by(id: removed.id)).to be_nil
    end

    it 'destroys all rules when given an empty array' do
      promotion.rules.create!(type: 'Spree::Promotion::Rules::ItemTotal')

      promotion.rules = []
      promotion.reload

      expect(promotion.rules).to be_empty
    end

    # Guards the PATCH /promotions response: removing a rule must drop it from
    # the in-memory collection WITHOUT a reload, since the admin serializer
    # renders `rule_ids` off the loaded association on the same object.
    it 'reflects a partial removal in the loaded collection without reload' do
      kept = promotion.rules.create!(type: 'Spree::Promotion::Rules::ItemTotal', preferences: { amount_min: 10 })
      removed = promotion.rules.create!(type: 'Spree::Promotion::Rules::FirstOrder')

      promotion.promotion_rules.load # eager-load, as the controller scope does

      promotion.rules = [{ id: kept.id, type: 'item_total' }]

      expect(promotion.promotion_rules.map(&:id)).to eq([kept.id])
      expect(promotion.promotion_rules.map(&:id)).not_to include(removed.id)
    end

    # Regression: assigning `product_ids` on a brand-new rule used to fail
    # because Rails autosaved the through-join rows before the parent
    # rule had an id, tripping `presence: true` on the join model.
    it 'builds a Product rule with product_ids in a single assignment' do
      promotion.rules = [{
        type: 'product',
        preferences: { match_policy: 'any' },
        product_ids: [product.id, other_product.id]
      }]
      promotion.reload

      rule = promotion.rules.first
      expect(rule).to be_a(Spree::Promotion::Rules::Product)
      expect(rule.products).to contain_exactly(product, other_product)
      expect(rule.preferred_match_policy).to eq('any')
    end

    it 'replaces product_ids on an existing Product rule' do
      rule = promotion.rules.create!(type: 'Spree::Promotion::Rules::Product')
      rule.products = [product]

      promotion.rules = [{ id: rule.id, type: 'product', product_ids: [other_product.id] }]
      promotion.reload

      expect(promotion.rules.first.products).to contain_exactly(other_product)
    end

    it 'builds a Taxon rule with category_ids' do
      promotion.rules = [{ type: 'category', category_ids: [category.id] }]
      promotion.reload

      rule = promotion.rules.first
      expect(rule).to be_a(Spree::Promotion::Rules::Category)
      expect(rule.categories).to contain_exactly(category)
    end

    # Regression: `category_ids=` on Rules::Taxon is a custom setter (not a
    # bare through-association writer), so `*_ids` deferral has to handle
    # any key ending in `_ids` on a new record — not just keys that match
    # an association name.
    it 'builds a Taxon rule on a new promotion using category_ids (custom setter)' do
      fresh = Spree::Promotion.new(name: 'Promo', code: 'CODE-29', starts_at: 1.hour.ago)
      fresh.rules = [{ type: 'category', category_ids: [category.id] }]
      fresh.save!

      rule = fresh.reload.rules.first
      expect(rule).to be_a(Spree::Promotion::Rules::Category)
      expect(rule.categories).to contain_exactly(category)
    end

    it 'defers application until after_save on a new promotion record' do
      promotion = Spree::Promotion.new(name: 'Promo', code: 'CODE-30', starts_at: 1.hour.ago)
      promotion.rules = [{ type: 'item_total', preferences: { amount_min: '25' } }]

      expect(promotion).to be_pending_rules_or_actions
      expect(promotion.rules).to be_empty

      promotion.save!
      promotion.reload

      expect(promotion.rules.size).to eq(1)
      expect(promotion.rules.first.preferred_amount_min).to eq(25)
    end

    # A dropped row answered the write with success and a promotion that
    # discounted nothing; the refusal names the kinds that would have worked.
    it 'refuses a row with an unknown type, naming the accepted ones' do
      expect { promotion.rules = [{ type: 'item_total' }, { type: 'NotARealRule' }] }.
        to raise_error(Spree::Preferences::InvalidPreferences) { |error|
          expect(error.failures).to contain_exactly(hash_including(pointer: '/rules/1/type'))
          expect(error.message).to include('NotARealRule is not a promotion rule offered here', 'item_total', 'first_order')
        }
    end

    it 'refuses a row with no type' do
      expect { promotion.rules = [{ preferences: { amount_min: '25' } }] }.
        to raise_error(Spree::Preferences::InvalidPreferences, %r{/rules/0/type: is required})
    end

    # The rollback undoes the database; the rows built before the refusal
    # must not linger in the loaded association for the next save to write.
    it 'keeps nothing of a refused list for a later save' do
      expect { promotion.rules = [{ type: 'item_total' }, { type: 'NotARealRule' }] }.
        to raise_error(Spree::Preferences::InvalidPreferences)

      promotion.save!

      expect(promotion.reload.rules).to be_empty
    end

    it 'saves nothing of a new promotion whose rows carry an unknown type' do
      fresh = Spree::Promotion.new(code: 'CODE-31', starts_at: 1.hour.ago, name: 'Unsaved')
      fresh.rules = [{ type: 'Spree::Promotion::Rules::ItemTotal' }]

      expect { fresh.save! }.to raise_error(Spree::Preferences::InvalidPreferences)
      expect(Spree::Promotion.where(name: 'Unsaved')).not_to exist
      # Still pending, so a retried save cannot persist the promotion bare.
      expect(fresh).to be_pending_rules_or_actions
    end

    # The rules write before the actions; a refused action rolls them back,
    # so a retry that corrects only the actions has to bring the rules too.
    it 'keeps every pending list when a later one is refused' do
      fresh = Spree::Promotion.new(code: 'CODE-32', starts_at: 1.hour.ago, name: 'Retried')
      fresh.rules = [{ type: 'first_order' }]
      fresh.actions = [{ type: 'NotARealAction' }]

      expect { fresh.save! }.to raise_error(Spree::Preferences::InvalidPreferences)

      fresh.actions = [{ type: 'free_shipping' }]
      fresh.save!

      expect(fresh.reload.rules.map { |rule| rule.class.api_type }).to eq(['first_order'])
      expect(fresh.actions.map { |action| action.class.api_type }).to eq(['free_shipping'])
    end

    it 'falls through to AR when assigned PromotionRule instances' do
      rule = Spree::Promotion::Rules::FirstOrder.new
      promotion.rules = [rule]

      expect(promotion.rules).to include(rule)
    end
  end

  describe '#actions=' do
    let(:promotion) { Spree::Promotion.create!(name: 'Promo', code: 'CODE-33', starts_at: 1.hour.ago) }

    it 'builds a CreateAdjustment action with a calculator hash' do
      promotion.actions = [{
        type: 'create_adjustment',
        calculator: {
          type: 'flat_rate',
          preferences: { amount: '7.5', currency: 'USD' }
        }
      }]
      promotion.reload

      action = promotion.actions.first
      expect(action).to be_a(Spree::Promotion::Actions::CreateAdjustment)
      expect(action.calculator).to be_a(Spree::Calculator::FlatRate)
      expect(action.calculator.preferred_amount).to eq(7.5)
      expect(action.calculator.preferred_currency).to eq('USD')
    end

    it 'updates the calculator type on an existing action' do
      action = promotion.actions.create!(
        type: 'Spree::Promotion::Actions::CreateAdjustment',
        calculator: Spree::Calculator::FlatRate.new(preferred_amount: 5)
      )

      promotion.actions = [{
        id: action.id,
        type: 'create_adjustment',
        calculator: { type: 'flat_percent_item_total', preferences: { flat_percent: '15' } }
      }]
      promotion.reload

      reloaded = promotion.actions.first
      expect(reloaded.id).to eq(action.id)
      expect(reloaded.calculator).to be_a(Spree::Calculator::FlatPercentItemTotal)
      expect(reloaded.calculator.preferred_flat_percent).to eq(15)
    end

    it 'refuses a calculator type the action does not offer' do
      expect {
        promotion.actions = [{ type: 'create_adjustment', calculator: { type: 'not_a_calculator' } }]
      }.to raise_error(Spree::Preferences::InvalidPreferences, %r{/actions/0/calculator/type})
    end

    it 'builds a FreeShipping action without a calculator' do
      promotion.actions = [{ type: 'free_shipping' }]
      promotion.reload

      expect(promotion.actions.first).to be_a(Spree::Promotion::Actions::FreeShipping)
    end

    it 'destroys actions omitted from the payload' do
      kept = promotion.actions.create!(type: 'Spree::Promotion::Actions::FreeShipping')
      removed = promotion.actions.create!(type: 'Spree::Promotion::Actions::CreateAdjustment')

      promotion.actions = [{ id: kept.id, type: 'free_shipping' }]
      promotion.reload

      expect(promotion.actions.pluck(:id)).to eq([kept.id])
      expect(Spree::PromotionAction.find_by(id: removed.id)).to be_nil
    end

    it 'defers application until after_save on a new promotion record' do
      promotion = Spree::Promotion.new(name: 'Promo', code: 'CODE-34', starts_at: 1.hour.ago)
      promotion.actions = [{ type: 'free_shipping' }]

      expect(promotion).to be_pending_rules_or_actions
      expect(promotion.actions).to be_empty

      promotion.save!
      promotion.reload

      expect(promotion.actions.size).to eq(1)
    end

    it 'reports an invalid action on the new promotion it was assigned to' do
      promotion = Spree::Promotion.new(name: 'Promo', code: 'CODE-35', starts_at: 1.hour.ago)
      promotion.actions = [{
        type: 'create_adjustment',
        calculator: { type: 'tiered_percent', preferences: { tiers: [{ threshold: '100', value: '150' }] } }
      }]

      expect(promotion.save).to be(false)
      expect(promotion.errors[:base].join).to include('between 0% and 100%')
      expect(promotion).not_to be_persisted
    end
  end

  describe 'rules and actions' do
    let(:promotion) { Spree::Promotion.create!(name: 'Promo', code: 'CODE-36', starts_at: 1.hour.ago) }

    # PostgreSQL returns unordered rows in heap order, and an update moves the
    # row to the end of it.
    it 'keeps creation order after the first row is updated' do
      actions = [
        promotion.actions.create!(type: 'Spree::Promotion::Actions::FreeShipping'),
        promotion.actions.create!(type: 'Spree::Promotion::Actions::CreateLineItems')
      ]
      rules = [
        promotion.rules.create!(type: 'Spree::Promotion::Rules::FirstOrder'),
        promotion.rules.create!(type: 'Spree::Promotion::Rules::ItemTotal')
      ]

      actions.first.touch
      rules.first.touch
      promotion.reload

      expect(promotion.actions.to_a).to eq(actions)
      expect(promotion.rules.to_a).to eq(rules)
    end
  end
end
