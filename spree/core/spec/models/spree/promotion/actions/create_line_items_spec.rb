require 'spec_helper'

describe Spree::Promotion::Actions::CreateLineItems, type: :model do
  use_record_fixtures

  let(:order) { spree_orders(:empty) }
  let(:action) { Spree::Promotion::Actions::CreateLineItems.create!(promotion: promotion) }
  let(:promotion) { Spree::Promotion.create!(name: 'Promo', code: 'CODE-1', starts_at: 1.hour.ago) }
  let(:shirt) { spree_variants(:large_mug) }
  let(:mug) { spree_variants(:large_hoodie) }
  let(:payload) { { order: order } }

  def empty_stock(variant)
    variant.stock_levels.update_all(backorderable: false)
    variant.stock_levels.each(&:reduce_count_on_hand_to_zero)
  end

  context '#perform' do
    before do
      allow(action).to receive_messages promotion: promotion
      action.promotion_action_line_items.create!(
        variant: mug,
        quantity: 1
      )
      action.promotion_action_line_items.create!(
        variant: shirt,
        quantity: 2
      )
    end

    context 'order is eligible' do
      before do
        allow(promotion).to receive_messages eligible: true
      end

      it 'adds line items to order with correct variant and quantity' do
        action.perform(payload)
        expect(order.line_items.count).to eq(2)
        line_item = order.line_items.find_by(variant_id: mug.id)
        expect(line_item).not_to be_nil
        expect(line_item.quantity).to eq(1)
      end

      it 'only adds the delta of quantity to an order' do
        Spree::Orders::AddItem.call(order: order, variant: shirt)
        action.perform(payload)
        line_item = order.line_items.find_by(variant_id: shirt.id)
        expect(line_item).not_to be_nil
        expect(line_item.quantity).to eq(2)
      end

      it "doesn't add if the quantity is greater" do
        Spree::Orders::AddItem.call(order: order, variant: shirt, quantity: 3)
        action.perform(payload)
        line_item = order.line_items.find_by(variant_id: shirt.id)
        expect(line_item).not_to be_nil
        expect(line_item.quantity).to eq(3)
      end

      it "doesn't try to add an item if it's out of stock" do
        empty_stock(mug)
        empty_stock(shirt)

        expect(action.perform(order: order)).to eq(false)
      end
    end
  end

  context 'when the promotable is a cart' do
    let(:cart) { spree_carts(:empty) }

    before do
      allow(action).to receive_messages promotion: promotion
      action.promotion_action_line_items.create!(variant: mug, quantity: 2)
    end

    it 'adds the gift to the cart' do
      expect(action.perform(order: cart)).to be(true)
      expect(cart.line_items.reload.find_by(variant_id: mug.id).quantity).to eq(2)
    end

    # Added anyway, it would hold checkout back over a line nobody chose.
    it "leaves out a gift the cart's market may not buy" do
      mug.product.update!(market_availability: 'all_except', market_ids: [cart.market.id])

      expect(action.perform(order: cart)).to be(false)
      expect(cart.line_items.reload.find_by(variant_id: mug.id)).to be_nil
    end

    it 'takes the gift back when the promotion stops applying' do
      # Through `activate` rather than `perform`, because it is `activate` that
      # joins the promotion to the cart — which is what marks the gift as ours.
      promotion.activate(order: cart)
      # Genuinely ineligible rather than stubbed: removing the gift recalculates
      # the cart, and the handler reloads the promotion from the database.
      Spree::Promotion::Rules::Product.create!(promotion: promotion).products << spree_variants(:large_jacket).product
      promotion.reload

      expect(action.revert(order: cart)).to be(true)
      expect(cart.line_items.reload.find_by(variant_id: mug.id)).to be_nil
    end

    it 'leaves the variant alone on a cart the promotion never applied to' do
      Spree.cart_add_item_workflow.call(cart: cart, variant: mug, quantity: 2)
      allow(promotion).to receive(:eligible?).and_return(false)

      expect(action.revert(order: cart)).to be_nil
      expect(cart.line_items.reload.find_by(variant_id: mug.id).quantity).to eq(2)
    end
  end

  describe 'pricing the gift' do
    let(:cart) { spree_carts(:empty) }
    let(:gift) { spree_variants(:large_mug).tap { |variant| variant.update!(prices: [{ currency: 'USD', amount: 15 }]) } }

    before { action.promotion_action_line_items.create!(variant: gift, quantity: 1) }

    def gift_line_item
      cart.line_items.reload.find_by(variant_id: gift.id)
    end

    it 'discounts the gift it adds down to nothing' do
      promotion.activate(order: cart)
      Spree.cart_recalculate_totals_workflow.call(cart: cart)

      expect(gift_line_item.quantity).to eq(1)
      expect(gift_line_item.discounts.sum(&:amount)).to eq(-15)

      cart.reload
      expect(cart.item_total).to eq(15)
      expect(cart.discount_total).to eq(-15)
      expect(cart.total).to eq(0)
    end

    it 'never gives away a product no promotion may discount' do
      gift.product.update_column(:promotionable, false)
      Spree.cart_add_item_workflow.call(cart: cart, variant: spree_variants(:large_hoodie).tap do |variant|
        variant.update!(prices: [{ currency: 'USD', amount: 20 }])
      end, quantity: 1)

      promotion.activate(order: cart)
      Spree.cart_recalculate_totals_workflow.call(cart: cart)

      expect(gift_line_item).to be_nil
    end

    it 'never gives away a product the promotion excludes' do
      Spree::Promotion::Rules::Product.create!(
        promotion: promotion,
        preferred_match_policy: 'none',
        product_ids_to_add: [gift.product_id]
      )
      promotion.reload
      Spree.cart_add_item_workflow.call(cart: cart, variant: spree_variants(:large_hoodie).tap do |variant|
        variant.update!(prices: [{ currency: 'USD', amount: 20 }])
      end, quantity: 1)

      promotion.activate(order: cart)
      Spree.cart_recalculate_totals_workflow.call(cart: cart)

      expect(gift_line_item).to be_nil
    end

    it 'skips a gift whose variant has been deleted' do
      gift.destroy
      Spree.cart_add_item_workflow.call(cart: cart, variant: spree_variants(:large_hoodie).tap do |variant|
        variant.update!(prices: [{ currency: 'USD', amount: 20 }])
      end, quantity: 1)

      expect { promotion.activate(order: cart) }.not_to raise_error
      expect(gift_line_item).to be_nil
    end

    it 'makes only Y free on a "buy X, get Y free" promotion' do
      qualifying = spree_variants(:large_hoodie).tap { |variant| variant.update!(prices: [{ currency: 'USD', amount: 20 }]) }
      Spree::Promotion::Rules::Product.create!(promotion: promotion).products << qualifying.product
      Spree.cart_add_item_workflow.call(cart: cart, variant: qualifying, quantity: 1)

      promotion.activate(order: cart)
      Spree.cart_recalculate_totals_workflow.call(cart: cart)

      expect(gift_line_item.quantity).to eq(1)
      expect(gift_line_item.discounts.sum(&:amount)).to eq(-15)
      expect(cart.line_items.reload.find_by(variant_id: qualifying.id).discounts).to be_empty

      cart.reload
      expect(cart.item_total).to eq(35)
      expect(cart.discount_total).to eq(-15)
      expect(cart.total).to eq(20)
    end

    context 'when the rules name the gift\'s own product' do
      before { Spree::Promotion::Rules::Product.create!(promotion: promotion).products << gift.product }

      it 'refuses the gift when the only qualifying line is the gift itself' do
        Spree.cart_add_item_workflow.call(cart: cart, variant: gift, quantity: 1)
        promotion.reload

        expect(promotion.activate(order: cart)).to be(false)
        expect(gift_line_item.discounts).to be_empty
        expect(cart.reload.total).to eq(15)
      end

      # The gift stops being free the moment it is the only thing qualifying,
      # and is not re-added, so the shopper can take it out themselves.
      it 'stops paying for the gift when the qualifying line goes' do
        qualifying = spree_variants(:large_hoodie).tap { |variant| variant.update!(prices: [{ currency: 'USD', amount: 20 }]) }
        promotion.promotion_rules.first.products << qualifying.product
        Spree.cart_add_item_workflow.call(cart: cart, variant: qualifying, quantity: 1)
        promotion.reload
        promotion.activate(order: cart)
        expect(gift_line_item.discounts.sum(&:amount)).to eq(-15)

        Spree.cart_remove_item_service.call(cart: cart, variant: qualifying, quantity: 1)

        expect(gift_line_item.discounts).to be_empty
        expect(cart.reload.total).to eq(15)
      end

      it 'gifts one once the shopper holds more than the gift covers' do
        Spree.cart_add_item_workflow.call(cart: cart, variant: gift, quantity: 3)
        promotion.reload

        promotion.activate(order: cart)
        Spree.cart_recalculate_totals_workflow.call(cart: cart)

        expect(gift_line_item.quantity).to eq(3)
        expect(gift_line_item.discounts.sum(&:amount)).to eq(-15)

        cart.reload
        expect(cart.item_total).to eq(45)
        expect(cart.discount_total).to eq(-15)
        expect(cart.total).to eq(30)
      end
    end

    it 'leaves units beyond the gifted quantity paid for' do
      Spree.cart_add_item_workflow.call(cart: cart, variant: gift, quantity: 3)

      expect(promotion.activate(order: cart)).to be(true)

      expect(gift_line_item.quantity).to eq(3)
      expect(gift_line_item.discounts.sum(&:amount)).to eq(-15)
    end

    # A $20 order is inside a 15..25 range; the $15 gift takes the item total
    # to $35 but does not count toward the rule that gave it.
    it 'keeps the gift free when its price would take the order out of range' do
      Spree::Promotion::Rules::ItemTotal.create!(
        promotion: promotion,
        preferred_operator_min: 'gte', preferred_amount_min: 15,
        preferred_operator_max: 'lte', preferred_amount_max: 25
      )
      qualifying = spree_variants(:large_hoodie).tap { |variant| variant.update!(prices: [{ currency: 'USD', amount: 20 }]) }
      Spree.cart_add_item_workflow.call(cart: cart, variant: qualifying, quantity: 1)
      promotion.reload

      expect(promotion.activate(order: cart)).to be(true)
      Spree.cart_recalculate_totals_workflow.call(cart: cart)

      cart.reload
      expect(promotion.eligible?(cart)).to be(true)
      expect(gift_line_item.discounts.sum(&:amount)).to eq(-15)
      expect(cart.item_total).to eq(35)
      expect(cart.total).to eq(20)
    end
  end

  # The gift keeps its price on its line and is paid for by a discount, so
  # without taking it out a spend threshold or a percentage off would count it.
  describe 'counting toward what the shopper spends' do
    let(:cart) { spree_carts(:empty) }
    let(:blender) { spree_variants(:large_mug).tap { |variant| variant.update!(prices: [{ currency: 'USD', amount: 20 }]) } }
    let(:gift) { spree_variants(:large_hoodie).tap { |variant| variant.update!(prices: [{ currency: 'USD', amount: 15 }]) } }
    let!(:ten_percent_over_50) do
      automatic_promotion.tap do |spend_promotion|
        spend_over(spend_promotion, 50)
        Spree::Promotion::Actions::CreateAdjustment.create!(
          promotion: spend_promotion,
          calculator: Spree::Calculator::FlatPercentItemTotal.new(preferred_flat_percent: 10)
        )
      end
    end

    def automatic_promotion
      Spree::Promotion.create!(name: 'Promo', starts_at: 1.hour.ago, kind: :automatic, code: nil, store: cart.store)
    end

    def spend_over(promotion, amount)
      Spree::Promotion::Rules::ItemTotal.create!(promotion: promotion, preferred_operator_min: 'gt', preferred_amount_min: amount)
    end

    def gift_with(promotion, variant = gift)
      described_class.create!(promotion: promotion).
        promotion_action_line_items.create!(variant: variant, quantity: 1)
    end

    def gift_promotion_buying(product)
      automatic_promotion.tap do |gift_promotion|
        Spree::Promotion::Rules::Product.create!(promotion: gift_promotion).products << product
        gift_with(gift_promotion)
      end
    end

    def add(variant, quantity)
      Spree.cart_add_item_workflow.call(cart: cart, variant: variant, quantity: quantity)
      cart.reload
    end

    def gift_line_item
      cart.line_items.reload.find_by(variant_id: gift.id)
    end

    def discount_from(promotion)
      cart.discounts.reload.where(promotion: promotion).sum(:amount)
    end

    context 'when another promotion gives the gift away' do
      before { gift_promotion_buying(blender.product) }

      it 'does not let the gift lift the order over a threshold' do
        add(blender, 2)

        expect(gift_line_item.discounts.sum(&:amount)).to eq(-15)
        expect(cart.item_total).to eq(55)
        expect(discount_from(ten_percent_over_50)).to eq(0)
        expect(cart.total).to eq(40)
      end

      it 'takes a percentage of the paid goods only' do
        add(blender, 3)

        expect(discount_from(ten_percent_over_50)).to eq(-6)
        expect(cart.total).to eq(54)
      end
    end

    it 'counts a copy of the gift the shopper pays for' do
      gift_promotion_buying(spree_products(:shirt))
      add(blender, 2)
      add(gift, 1)

      expect(discount_from(ten_percent_over_50)).to eq(-5.5)
      expect(cart.total).to eq(49.5)
    end

    it 'counts the gift until its promotion applies to the cart and discounts it' do
      add(blender, 2)
      add(gift, 1)
      gift_promotion = gift_promotion_buying(blender.product)

      Spree.cart_recalculate_totals_workflow.call(cart: cart)

      expect(discount_from(gift_promotion)).to eq(0)
      expect(discount_from(ten_percent_over_50)).to eq(-5.5)
    end

    context 'when the gift promotion has its own threshold' do
      before do
        gift_promotion = automatic_promotion
        spend_over(gift_promotion, 50)
        gift_with(gift_promotion)
      end

      it 'takes the gift back once the paid goods fall below it' do
        add(blender, 3)
        expect(gift_line_item.discounts.sum(&:amount)).to eq(-15)

        Spree.cart_upsert_items_workflow.call(cart: cart, items: [{ variant_id: blender.id, quantity: 2 }])

        expect(gift_line_item).to be_nil
        expect(cart.reload.total).to eq(40)
      end

      it 'settles beside a second gift promotion with a threshold of its own' do
        second_gift = spree_variants(:large_poster)
        second_promotion = automatic_promotion
        spend_over(second_promotion, 50)
        gift_with(second_promotion, second_gift)

        add(blender, 3)

        expect(cart.line_items.map(&:variant_id)).to contain_exactly(blender.id, gift.id, second_gift.id)
        expect(discount_from(ten_percent_over_50)).to eq(-6)
        expect(cart.total).to eq(54)
      end
    end
  end

  describe '#gifted_quantity_of' do
    it 'gives the gift once over the lines of one variant kept apart by customer input' do
      action.promotion_action_line_items.create!(variant: mug, quantity: 1)
      first = Spree::LineItem.create!(price: 10, order: order, variant: mug, quantity: 1)
      second = Spree::LineItem.create!(price: 10, order: order, variant: mug, quantity: 1)

      expect([action.gifted_quantity_of(first), action.gifted_quantity_of(second)]).to eq([1, 0])
      expect(order.reload.quantity_of(mug)).to eq(2)
    end
  end

  describe '#item_available?' do
    let(:item_out_of_stock) do
      action.promotion_action_line_items.create!(variant: mug, quantity: 1)
    end

    let(:item_in_stock) do
      action.promotion_action_line_items.create!(variant: shirt, quantity: 1)
    end

    it 'returns false if the item is out of stock' do
      empty_stock(mug)
      expect(action.item_available?(item_out_of_stock)).to be false
    end

    it 'returns true if the item is in stock' do
      expect(action.item_available?(item_in_stock)).to be true
    end
  end

  describe '#handle_promotion_action_line_items' do
    let(:promotion_action_line_items_attributes) do
      {
        '0' => { 'variant_id' => shirt.id, 'quantity' => 1 },
        '1' => { 'variant_id' => mug.id, 'quantity' => 2 }
      }
    end

    before do
      action.promotion_action_line_items_attributes = promotion_action_line_items_attributes
    end

    it 'creates new promotion action line items' do
      expect { action.save! }.to change(action.promotion_action_line_items, :count).by(2)

      expect(action.promotion_action_line_items.find_by(variant_id: shirt.id).quantity).to eq(1)
      expect(action.promotion_action_line_items.find_by(variant_id: mug.id).quantity).to eq(2)
    end

    context 'with existing promotion action line items' do
      before do
        action.save!
        # Submit the full desired set — both rows present, shirt's quantity bumped.
        action.promotion_action_line_items_attributes = {
          '0' => { 'variant_id' => shirt.id, 'quantity' => 3 },
          '1' => { 'variant_id' => mug.id, 'quantity' => 2 }
        }
      end

      it 'updates existing promotion action line items in place' do
        expect { action.save! }.not_to change(action.promotion_action_line_items, :count)
        expect(action.promotion_action_line_items.find_by(variant_id: shirt.id).quantity).to eq(3)
        expect(action.promotion_action_line_items.find_by(variant_id: mug.id).quantity).to eq(2)
      end
    end

    context 'with rows omitted from the desired set' do
      before do
        action.save!
        # Omitting `mug` from the submitted set deletes it; the list is
        # the desired state, not a diff. Mirrors the API v3 flat payload.
        action.promotion_action_line_items_attributes = {
          '0' => { 'variant_id' => shirt.id, 'quantity' => 1 }
        }
      end

      it 'removes the omitted rows' do
        expect { action.save! }.to change(action.promotion_action_line_items, :count).by(-1)
        expect(action.promotion_action_line_items.find_by(variant_id: shirt.id)).to be_present
        expect(action.promotion_action_line_items.find_by(variant_id: mug.id)).to be_nil
      end
    end
  end

  # A gift the promotion's store cannot sell is dropped rather than written
  # as a row with no variant.
  context 'when given a variant from another store' do
    let(:foreign_variant) do
      Spree::Product.create!(
        name: 'Product 1',
        sku: 'PRODUCT-1',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        store: spree_stores(:other)
      ).default_variant
    end

    it 'drops it' do
      action.promotion_action_line_items_attributes = [
        { 'variant_id' => foreign_variant.prefixed_id, 'quantity' => 1 }
      ]
      action.save!

      expect(action.promotion_action_line_items.reload).to be_empty
    end

    it 'drops it when sent as a raw id' do
      action.promotion_action_line_items_attributes = [
        { 'variant_id' => foreign_variant.id, 'quantity' => 1 }
      ]
      action.save!

      expect(action.promotion_action_line_items.reload).to be_empty
    end
  end
end
