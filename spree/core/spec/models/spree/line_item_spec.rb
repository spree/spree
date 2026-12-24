require 'spec_helper'

describe Spree::LineItem, type: :model do
  use_record_fixtures

  let!(:store) { @default_store }
  let(:order) { spree_orders(:draft) }
  let(:line_item) { order.line_items.first }

  def pack(line_item)
    Spree::FulfillmentItem.create!(
      quantity: 1,
      status: 'on_hand',
      line_item: line_item,
      order: line_item.order,
      variant: line_item.variant,
      fulfillment: spree_fulfillments(:empty_parcel)
    )
  end

  describe 'shared behaviour' do
    let(:new_record) { Spree::LineItem.new(order: spree_orders(:empty), variant: spree_variants(:shirt), quantity: 1, price: 10) }

    it_behaves_like 'metadata'
    it_behaves_like 'lifecycle events'
  end

  describe '#owner (cart/order split)' do
    let(:cart) { spree_carts(:empty) }

    it 'requires exactly one of cart or order' do
      li = Spree::LineItem.new(order: spree_orders(:empty), variant: spree_variants(:shirt), quantity: 1, price: 10)
      expect(li).to be_valid

      li.cart = cart
      expect(li).not_to be_valid

      li.order = nil
      li.currency = cart.currency
      expect(li).to be_valid
      expect(li.owner).to eq(cart)

      li.cart = nil
      expect(li).not_to be_valid
    end

    it 'copies the currency from a cart owner' do
      li = Spree::LineItem.create!(variant: spree_variants(:shirt), quantity: 1, price: 10, order: nil, cart: cart, currency: nil)

      expect(li.currency).to eq(cart.currency)
      expect(li.owner).to eq(cart)
    end
  end

  describe '#ensure_valid_quantity' do
    context 'quantity.nil?' do
      before do
        line_item.quantity = nil
        line_item.valid?
      end

      it { expect(line_item.quantity).to be_zero }
    end

    context 'quantity < 0' do
      before do
        line_item.quantity = -1
        line_item.valid?
      end

      it { expect(line_item.quantity).to be_zero }
    end

    context 'quantity = 0' do
      before do
        line_item.quantity = 0
        line_item.valid?
      end

      it { expect(line_item.quantity).to be_zero }
    end

    context 'quantity > 0' do
      let(:original_quantity) { 1 }

      before do
        line_item.quantity = original_quantity
        line_item.valid?
      end

      it { expect(line_item.quantity).to eq(original_quantity) }
    end
  end

  context '#discontinued' do
    it 'fetches discontinued products' do
      line_item.product.discontinue!
      expect(line_item.reload.product).to be_a Spree::Product
    end

    it 'fetches discontinued variants' do
      line_item.variant.discontinue!
      expect(line_item.reload.variant).to be_a Spree::Variant
    end
  end

  # Inventory verification is NOT gated on digitality: a digital variant can
  # be stock-limited (licences, seats, tickets), and the Digital provider
  # issues one link per fulfillment unit. Tracking is decided per variant by
  # should_track_inventory?, never by the order being all-digital.
  describe 'inventory verification on a digital order' do
    let(:digital_profile) do
      Spree::DeliveryProfiles::Digital.find_by(store: store) || Spree::DeliveryProfiles::Digital.create!(
        name: 'Digital 1',
        store: store
      )
    end
    let(:licence_product) { spree_products(:shirt).tap { |product| product.update!(delivery_profile: digital_profile) } }
    let(:licence_variant) do
      licence_product.default_variant.tap do |variant|
        variant.update!(track_inventory: true)
        variant.digital_assets << Spree::DigitalAsset.create!(
          attachment: attachable_fixture('thinking-cat.jpg'),
          variant: variant
        )
      end
    end
    let(:order) { spree_orders(:placed) }

    # The order must ALREADY be all-digital when the item saves — that is the
    # state in which an order-level digitality gate suppresses verification
    # (on the first digital item the order's line_items cache is still empty,
    # so `digital?` is false and any such gate passes by accident).
    before do
      order.line_items.destroy_all
      Spree::LineItem.create!(price: 10, order: order, variant: licence_variant, quantity: 1)
      order.reload
    end

    it 'builds fulfillment items for a stock-limited digital variant' do
      second_licence = spree_products(:cap).tap { |product| product.update!(delivery_profile: digital_profile) }.default_variant
      second_licence.update!(track_inventory: true)

      line_item = Spree::LineItem.create!(price: 10, order: order, variant: second_licence, quantity: 2)

      expect(line_item.reload.inventory_units.sum(&:quantity)).to eq(2)
    end

    # Adding to a placed order promises stock rather than moving it; the
    # shelf empties when the parcel does.
    it 'allocates stock for a tracked digital variant' do
      second_licence = spree_products(:cap).tap { |product| product.update!(delivery_profile: digital_profile) }.default_variant
      second_licence.update!(track_inventory: true)
      stock_level = second_licence.stock_levels.find_by!(stock_location: spree_stock_locations(:warehouse))
      stock_level.set_count_on_hand(5)

      expect {
        Spree::LineItem.create!(price: 10, order: order, variant: second_licence, quantity: 2)
      }.to change { stock_level.reload.allocated_count }.from(0).to(2)

      expect(stock_level.reload.count_on_hand).to eq(5)
    end
  end

  context '#destroy' do
    let!(:line_item) { order.line_items.first }

    it 'deletes inventory units' do
      expect { line_item.destroy }.to change { line_item.inventory_units.count }.from(1).to(0)
    end

    # Regression test for: destroying a line item on a completed order whose
    # inventory units had already been cleared was leaving an orphan inventory
    # unit on the shipment with `line_item_id` pointing to the just-destroyed
    # line item. Cause: `before_destroy :verify_order_inventory_before_destroy`
    # ran `OrderInventory#verify` which saw `units_count (0) < line_item.quantity (1)`
    # and called `add_to_shipment` -> `set_up_inventory`, creating a new IU via
    # `shipment.inventory_units.create(...)`. The line_item's `inventory_units`
    # association was already loaded (and empty), so AR's `dependent: :destroy`
    # cascade had nothing to iterate and the new IU survived. The fix passes
    # `removing: true` so verify only ever removes when called from before_destroy.
    context 'on a completed order whose inventory units were already cleared' do
      let(:order) { spree_orders(:placed) }
      let(:line_item) { order.line_items.first }
      let(:shipment) { order.fulfillments.first }
      let(:other_line_item) do
        Spree::LineItem.create!(price: 10, order: order, variant: spree_variants(:cap), quantity: 1).tap do |li|
          shipment.set_up_inventory('on_hand', li.variant, order, li, 1)
        end
      end

      before do
        other_line_item
        # Simulate the production state: the line item we are about to destroy
        # has zero inventory units left on its shipments (e.g. removed by a
        # prior partial action), but other line items on the same shipment do.
        shipment.inventory_units.where(line_item_id: line_item.id).delete_all
        shipment.inventory_units.reload
      end

      it 'does not leave an orphaned inventory unit on the shipment' do
        line_item_id = line_item.id
        line_item.destroy

        # The destroyed line item's id must not be referenced by any inventory
        # unit on the shipment afterwards.
        orphaned = shipment.inventory_units.where(line_item_id: line_item_id)
        expect(orphaned).to be_empty
      end

      it 'does not create a new inventory unit during destroy' do
        expect { line_item.destroy }.not_to change { shipment.inventory_units.count }
      end
    end
  end

  context '#save' do
    context 'line item changes' do
      before do
        line_item.quantity = line_item.quantity + 1
      end

      # Regression guard for #4671 — a quantity change must move the tax
      # basis. Typed rows are rebuilt by the order-level recalculation that
      # every cart/checkout flow runs after the save.
      it 'refreshes tax through the order recalculation' do
        line_item.save
        line_item.order.recalculate_totals!

        expect(line_item.reload.pre_tax_amount).to eq(line_item.price * line_item.quantity)
      end
    end

    context 'line item does not change' do
      it 'does not trigger price recalculation' do
        expect(line_item).not_to receive(:recalculate_price)
        line_item.save
      end
    end

    context 'target_fulfillment is provided' do
      it 'verifies inventory' do
        line_item.target_fulfillment = Spree::Fulfillment.new
        expect_any_instance_of(Spree::OrderInventory).to receive(:verify)
        line_item.save
      end
    end
  end

  context '#create' do
    let(:variant) { spree_variants(:large_mug) }

    before do
      Spree::TaxRate.create!(name: 'Tax Rate 1', amount: 0.1, country_code: rate_country&.iso, tax_category: variant.tax_category)
    end

    context 'when a rate covers the order destination' do
      let(:rate_country) { order.tax_address.country }

      it 'creates a tax adjustment' do
        Spree::Orders::AddItem.call(order: order, variant: variant)
        line_item = order.find_line_item_by_variant(variant)
        expect(line_item.tax_lines.count).to eq(1)
      end
    end

    context 'when the only rate belongs to another country' do
      let(:rate_country) { Spree::Country.by_iso('FR') }

      it 'does not create a tax adjustment' do
        Spree::Orders::AddItem.call(order: order, variant: variant)

        line_item = order.find_line_item_by_variant(variant)
        expect(line_item.tax_lines.count).to eq(0)
      end
    end
  end

  # Test for #3391
  context '#copy_price' do
    let(:variant) { line_item.variant }

    it "copies over a variant's prices" do
      line_item.price = nil
      line_item.cost_price = nil
      line_item.currency = nil
      line_item.copy_price
      variant = line_item.variant
      expect(line_item.price).to eq(variant.amount_in(order.currency))
      expect(line_item.cost_price).to eq(variant.cost_price)
      expect(line_item.currency).to eq(order.currency)
    end

    context 'when the cost is recorded in another currency than the order' do
      before { variant.update_columns(cost_currency: order.currency == 'EUR' ? 'USD' : 'EUR') }

      # Reports subtract the line's cost from sales in the order's currency, so
      # a cost in another currency is left out rather than counted as this one.
      it 'leaves the line uncosted' do
        line_item.cost_price = nil
        line_item.copy_price
        expect(line_item.cost_price).to be_nil
      end
    end

    context "variant price amount is equal 0" do
      before do
        variant.prices.where(currency: order.currency).update_all(amount: 0.0)
        line_item.price = nil
        line_item.copy_price
      end

      it "copies over a variant's price" do
        expect(line_item.price).to eq(0)
      end

      it "should be valid" do
        expect(line_item).to be_valid
      end
    end

    context 'no price available in the selected currency' do
      before do
        variant.prices.where(currency: order.currency).delete_all
        line_item.price = nil
        line_item.copy_price
      end

      it "doesn't copy the price" do
        expect(line_item.price).to be_nil
      end

      it "shouldn't be valid" do
        expect(line_item).not_to be_valid
      end
    end
  end

  # test for copying prices when the vat changes
  describe '#update_price' do
    let(:currency)  { 'EUR' }
    let(:order)     { spree_orders(:empty).tap { |order| order.update_columns(currency: currency) } }
    let(:product)   { spree_products(:lamp) }
    let!(:line_item) { Spree::LineItem.create!(order: order, currency: currency, variant: product.default_variant, quantity: 1, price: 10) }
    let!(:price)     { Spree::Price.create!(currency: currency, variant: product.default_variant, amount: 12) }

    it 'copies over a variants differing price for another vat zone' do
      line_item.price = 10
      line_item.update_price
      expect(line_item.price).to eq(12)
    end
  end

  # Test for #3481
  context '#copy_tax_category' do
    it "copies over a variant's tax category" do
      line_item.tax_category = nil
      line_item.copy_tax_category
      expect(line_item.tax_category).to eq(line_item.variant.tax_category)
    end
  end

  describe '#discounted_amount' do
    it 'returns the amount minus any discounts' do
      line_item.price = 10
      line_item.quantity = 2
      line_item.taxable_adjustment_total = -5
      expect(line_item.discounted_amount).to eq(15)
    end
  end

  describe '#discounted_amount_for' do
    before do
      line_item.price = 10
      line_item.quantity = 3
      line_item.taxable_adjustment_total = -10
    end

    it 'rounds a share that does not divide evenly to the currency' do
      expect(line_item.discounted_amount_for(1)).to eq(6.67)
    end

    it 'comes to the whole discounted line for every unit' do
      expect(line_item.discounted_amount_for(3)).to eq(20)
    end

    it 'is never negative' do
      line_item.taxable_adjustment_total = -40

      expect(line_item.discounted_amount_for(1)).to eq(0)
    end
  end

  describe '#currency' do
    it "defaults to the order's currency" do
      line_item = Spree::LineItem.new(
        variant: spree_variants(:shirt),
        quantity: 1,
        price: 10,
        order: Spree::Order.new(customer: spree_customers(:jane), currency: 'EUR'),
        currency: nil
      )
      line_item.valid?

      expect(line_item.currency).to eq('EUR')
    end
  end

  describe '#discounted_money' do
    it 'returns a money object with the discounted amount' do
      expect(line_item.discounted_money.to_s).to eq '$10.00'
    end
  end

  describe '#money' do
    before do
      line_item.price = 3.50
      line_item.quantity = 2
    end

    it 'returns a Spree::Money representing the total for this line item' do
      expect(line_item.money.to_s).to eq('$7.00')
    end
  end

  describe '#single_money' do
    before do
      line_item.price = 3.50
      line_item.quantity = 2
    end

    it 'returns a Spree::Money representing the price for one variant' do
      expect(line_item.single_money.to_s).to eq('$3.50')
    end
  end

  context 'has inventory (completed order so items were already unstocked)' do
    let(:order) { Spree::Order.create(email: 'spree@example.com') }
    let(:variant) { spree_variants(:large_mug) }

    context 'nothing left on stock' do
      before do
        variant.stock_levels.update_all count_on_hand: 5, backorderable: false
        Spree::Orders::AddItem.call(order: order, variant: variant, quantity: 5)
        order.rebuild_fulfillments!
        Spree.order_complete_workflow.call(order: order, payment_pending: true)
        order.reload
      end

      it 'allows to decrease item quantity' do
        line_item = order.line_items.first
        line_item.quantity -= 1
        line_item.target_fulfillment = order.fulfillments.first
        line_item.valid?

        expect(line_item.errors).to be_empty
      end

      it 'doesnt allow to increase item quantity' do
        line_item = order.line_items.first
        line_item.quantity += 2
        line_item.target_fulfillment = order.fulfillments.first
        line_item.valid?

        expect(line_item.errors).not_to be_empty
        expect(line_item.errors.messages[:quantity]).to be_present
      end
    end

    context '2 items left on stock' do
      before do
        variant.stock_levels.update_all count_on_hand: 7, backorderable: false
        Spree::Orders::AddItem.call(order: order, variant: variant, quantity: 5)
        order.rebuild_fulfillments!
        Spree.order_complete_workflow.call(order: order, payment_pending: true)
        order.reload
      end

      it 'allows to increase quantity up to stock availability' do
        line_item = order.line_items.first
        line_item.quantity += 2
        line_item.target_fulfillment = order.fulfillments.first
        line_item.valid?

        expect(line_item.errors).to be_empty
      end

      it 'doesnt allow to increase quantity over stock availability' do
        line_item = order.line_items.first
        line_item.quantity += 3
        line_item.target_fulfillment = order.fulfillments.first
        line_item.valid?

        expect(line_item.errors).not_to be_empty
        expect(line_item.errors.messages[:quantity]).to be_present
      end
    end
  end

  context 'currency same as order.currency' do
    it 'is a valid line item' do
      line_item = order.line_items.first
      line_item.currency = order.currency
      line_item.valid?

      expect(line_item.errors).to be_empty
    end
  end

  context 'currency different than order.currency' do
    it 'is not a valid line item' do
      line_item = order.line_items.first
      line_item.currency = 'no currency'
      line_item.valid?

      expect(line_item.errors).not_to be_empty
      expect(line_item.errors.messages[:currency]).to be_present
    end
  end

  describe '#options=' do
    it 'updates the data provided in the options' do
      line_item.options = { price: 123 }
      expect(line_item.price).to eq 123
    end

    it 'updates the price based on the options provided' do
      expect(line_item).to receive(:gift_wrap=).with(true)
      expect(line_item.variant).to receive(:gift_wrap_price_modifier_amount_in).with('USD', true).and_return 1.99
      line_item.options = { gift_wrap: true }
      expect(line_item.price).to eq 21.98
    end
  end

  describe 'precision of pre_tax_amount' do
    let(:line_item) { spree_line_items(:unpacked).tap { |item| item.update!(pre_tax_amount: 4.2051) } }

    it 'keeps four digits of precision even when reloading' do
      # prevent it from updating pre_tax_amount
      allow_any_instance_of(Spree::LineItem).to receive(:update_tax_charge)
      expect(line_item.reload.pre_tax_amount).to eq(4.2051)
    end
  end

  describe '#update_price_from_modifier' do
    context 'with specified currency' do
      let(:line_item) { spree_line_items(:unpacked) }

      it 'sets currency' do
        expect do
          line_item.send(:update_price_from_modifier, 'EUR', {})
        end.to change(line_item, :currency).to('EUR').from('USD')
      end

      context 'variant with price in this currency' do
        it 'sets the proper price' do
          line_item.variant.prices.create(amount: 10, currency: 'EUR')
          expect(line_item.variant).to receive(:gift_wrap_price_modifier_amount_in).with('EUR', true).and_return 1.99
          expect do
            line_item.send(:update_price_from_modifier, 'EUR', gift_wrap: true)
          end.to change { line_item.price.to_f }.to(11.99)
        end
      end

      context 'variant without price in this currency' do
        it 'sets the proper price' do
          expect(line_item.variant).to receive(:gift_wrap_price_modifier_amount_in).with('EUR', true).and_return 1.99
          expect do
            line_item.send(:update_price_from_modifier, 'EUR', gift_wrap: true)
          end.to change { line_item.price.to_f }.to(1.99)
        end
      end
    end

    context 'without currency' do
      let(:line_item) do
        Spree::LineItem.create!(
          quantity: 1,
          price: 10,
          order: spree_orders(:empty),
          variant: spree_variants(:large_poster)
        )
      end

      before do
        line_item.order.currency = nil
      end

      it 'sets the proper price' do
        expect(line_item.variant).to receive(:gift_wrap_price_modifier_amount).with(true).and_return 1.99
        expect do
          line_item.send(:update_price_from_modifier, nil, gift_wrap: true)
        end.to change { line_item.price.to_f }.to(11.99).from(10)
      end
    end
  end

  describe '#shipments' do
    let(:line_item) { spree_line_items(:unpacked) }
    let(:inventory_unit) { pack(line_item) }
    let!(:shipment) { inventory_unit.fulfillment }

    it 'returns the shipments for the line item' do
      expect(line_item.shipments).to eq([shipment])
    end
  end

  describe '#delivery_cost' do
    let(:line_item) { spree_line_items(:unpacked) }
    let(:inventory_unit) { pack(line_item) }
    let(:shipment) { inventory_unit.fulfillment.tap { |fulfillment| fulfillment.update_columns(cost: 10) } }

    it 'returns the shipping cost for the line item' do
      shipment
      expect(line_item.delivery_cost).to eq(10)
    end

    context 'when the shipment is canceled' do
      it 'returns 0' do
        shipment.update!(status: 'canceled')
        expect(line_item.delivery_cost).to eq(0)
      end
    end

    context 'when the shipment is not present' do
      it 'returns 0' do
        expect(line_item.delivery_cost).to eq(0)
      end
    end

    context 'when the shipment cost is 0' do
      it 'returns 0' do
        shipment.update(cost: 0)
        expect(line_item.delivery_cost).to eq(0)
      end
    end

    context 'when one fulfillment holds several of this line item units' do
      let(:line_item) { spree_line_items(:unpacked).tap { |item| item.update!(quantity: 2) } }

      it 'counts that fulfillment once, not once per unit' do
        second_unit = pack(line_item)
        shipment.fulfillment_items << second_unit

        expect(line_item.reload.delivery_cost).to eq(10)
      end
    end

    context 'when a canceled fulfillment precedes an active one' do
      let(:line_item) { spree_line_items(:unpacked).tap { |item| item.update!(quantity: 2) } }

      # The canceled one must be visited first, otherwise a premature `return`
      # would reach the active cost anyway and the guard would look correct.
      it 'still charges the active fulfillment' do
        shipment.update_columns(cost: 10, status: 'canceled')

        active = Spree::Fulfillment.create!(cost: 10, order: shipment.order, stock_location: shipment.stock_location)
        active.fulfillment_items << pack(line_item)

        line_item.reload
        expect(line_item.fulfillments.first).to eq(shipment)

        expect(line_item.delivery_cost).to eq(10)
      end
    end
  end

  describe '#amount' do
    let(:variant) { spree_variants(:large_poster) }
    let(:line_item) { Spree::LineItem.new(order: spree_orders(:empty), price: 10, variant: variant, quantity: 2) }

    it 'returns the amount for the line item' do
      expect(line_item.amount).to eq(20)
    end
  end

  describe '#display_amount' do
    let(:variant) { spree_variants(:large_poster) }
    let(:line_item) { Spree::LineItem.new(order: spree_orders(:empty), price: 10, variant: variant, quantity: 2) }

    it 'returns the amount for the line item' do
      expect(line_item.display_amount.to_s).to eq('$20.00')
    end
  end

  describe '#compare_at_amount' do
    let(:variant) { spree_variants(:large_mug) }
    let(:line_item) { Spree::LineItem.new(order: spree_orders(:empty), price: 10, variant: variant, quantity: 2, currency: 'USD') }

    context 'when compare_at_price is set' do
      before { variant.set_price('USD', 19.99, 15) }

      it 'returns the compare at amount for the line item' do
        expect(line_item.compare_at_amount).to eq(30)
      end
    end

    context 'when compare_at_price is nil' do
      it 'returns zero' do
        expect(line_item.compare_at_amount).to eq(0)
        expect(line_item.display_compare_at_amount.to_s).to eq('$0.00')
      end
    end

    context 'when compare_at_price is zero' do
      before { variant.set_price('USD', 19.99, 0) }

      it 'returns zero' do
        expect(line_item.compare_at_amount).to eq(0)
        expect(line_item.display_compare_at_amount.to_s).to eq('$0.00')
      end
    end
  end

  describe '#display_compare_at_amount' do
    let(:variant) { spree_variants(:large_mug) }
    let(:line_item) { Spree::LineItem.new(order: spree_orders(:empty), price: 10, variant: variant, quantity: 2, currency: 'USD') }

    before { variant.set_price('USD', 19.99, 15) }

    it 'returns the compare at amount for the line item' do
      expect(line_item.display_compare_at_amount.to_s).to eq('$30.00')
    end
  end

  describe '#item_weight' do
    let(:variant) { spree_variants(:large_mug) }
    let(:line_item) { Spree::LineItem.new(order: spree_orders(:empty), price: 10, variant: variant, quantity: 2) }

    it 'returns the weight for the line item' do
      expect(line_item.item_weight).to eq(20)
    end
  end

  describe '#recalculate_price' do
    let(:variant) { spree_variants(:large_poster) }
    let(:order) { spree_orders(:empty) }
    let(:line_item) { Spree::LineItem.create!(price: 10, order: order, variant: variant, quantity: 5) }

    context 'with volume-based pricing' do
      let!(:price_list) { Spree::PriceList.create!(name: 'Price List 1', status: 'active', store: store) }
      let!(:volume_rule) { Spree::PriceRules::VolumeRule.create!(price_list: price_list, preferred_min_quantity: 100) }
      let!(:volume_price) { Spree::Price.create!(variant: variant, currency: 'USD', amount: 7.00, price_list: price_list) }

      it 'updates price when quantity increases to meet volume threshold' do
        expect(line_item.price).to eq(10.00)
        expect(line_item.price_list_id).to be_nil

        line_item.update!(quantity: 120)

        expect(line_item.reload.price).to eq(7.00)
        expect(line_item.price_list_id).to eq(price_list.id)
      end

      it 'reverts to base price when quantity decreases below volume threshold' do
        # First get the volume price
        line_item.update!(quantity: 120)
        expect(line_item.reload.price).to eq(7.00)

        # Then decrease below threshold
        line_item.update!(quantity: 50)
        expect(line_item.reload.price).to eq(10.00)
        expect(line_item.price_list_id).to be_nil
      end

      context 'when order is completed' do
        before do
          order.update_column(:completed_at, Time.current)
        end

        it 'does not update price when quantity changes' do
          original_price = line_item.price
          original_price_list_id = line_item.price_list_id

          line_item.update!(quantity: 120)

          expect(line_item.reload.price).to eq(original_price)
          expect(line_item.price_list_id).to eq(original_price_list_id)
        end
      end

      context 'when the line carries a negotiated (manual) price' do
        before do
          line_item.update_columns(price: 8.5, price_source: Spree::LineItem::MANUAL_PRICE_SOURCE)
        end

        it 'survives a quantity change that would otherwise hit a volume break' do
          line_item.update!(quantity: 120)

          expect(line_item.reload.price).to eq(8.5)
          expect(line_item.price_source).to eq('manual')
        end
      end
    end

    context 'without volume-based pricing' do
      it 'does not change price when quantity changes' do
        original_price = line_item.price

        line_item.update!(quantity: 100)

        expect(line_item.reload.price).to eq(original_price)
      end
    end

    context 'when creating line item with quantity meeting volume threshold' do
      let!(:price_list) { Spree::PriceList.create!(name: 'Price List 2', status: 'active', store: store) }
      let!(:volume_rule) { Spree::PriceRules::VolumeRule.create!(price_list: price_list, preferred_min_quantity: 10) }
      let!(:volume_price) { Spree::Price.create!(variant: variant, currency: 'USD', amount: 7.00, price_list: price_list) }

      it 'applies volume price on initial creation' do
        result = Spree::Orders::AddItem.call(order: order, variant: variant, quantity: 15)
        expect(result.success?).to be true

        new_line_item = order.line_items.find_by(variant: variant)
        expect(new_line_item.price).to eq(7.00)
        expect(new_line_item.price_list_id).to eq(price_list.id)
      end

      it 'does not apply volume price when quantity is below threshold' do
        result = Spree::Orders::AddItem.call(order: order, variant: variant, quantity: 5)
        expect(result.success?).to be true

        new_line_item = order.line_items.find_by(variant: variant)
        expect(new_line_item.price).to eq(10.00)
        expect(new_line_item.price_list_id).to be_nil
      end
    end
  end

  describe '#discounted_price' do
    subject(:discounted_price) { line_item.discounted_price }

    let(:line_item) do
      Spree::LineItem.create!(
        order: spree_orders(:empty),
        variant: spree_variants(:shirt),
        price: 10,
        quantity: quantity
      )
    end
    let(:quantity) { 4 }
    let(:promo_total) { -5 }

    before do
      line_item.update_column(:discount_total, promo_total)
    end

    it 'returns the discounted price for the line item' do
      expect(discounted_price).to eq(8.75)
    end

    context 'when line item promo_total is zero' do
      let(:promo_total) { 0 }

      it 'returns the price for the line item' do
        expect(discounted_price).to eq(10)
      end
    end

    context 'when quantity is zero' do
      let(:quantity) { 0 }

      it 'returns the price for the line item' do
        expect(discounted_price).to eq(10)
      end
    end
  end

  describe 'seller' do
    let(:store) { @default_store }
    let(:seller) { Spree::Seller.create!(store: store, name: 'Sparks Audio') }
    let(:cart) { spree_carts(:empty) }

    it "snapshots the seller from the line's product" do
      product = spree_products(:shirt).tap { |product| product.update!(seller: seller) }

      line_item = Spree::LineItem.create!(price: 10, cart: cart, variant: product.default_variant, quantity: 1)

      expect(line_item.reload.seller).to eq(seller)
    end

    # Nil is the operator's own catalog, which is every line on a store that
    # sells nothing but its own.
    it 'leaves a first-party line without a seller' do
      product = spree_products(:shirt)

      line_item = Spree::LineItem.create!(price: 10, cart: cart, variant: product.default_variant, quantity: 1)

      expect(line_item.reload.seller_id).to be_nil
    end

    it 'follows the product while the line is still in a cart' do
      product = spree_products(:shirt)
      line_item = Spree::LineItem.create!(price: 10, cart: cart, variant: product.default_variant, quantity: 1)

      product.update!(seller: seller)
      line_item.reload.update!(quantity: 2)

      expect(line_item.reload.seller).to eq(seller)
    end

    # An admin draft is persisted but not placed, so its lines keep following
    # the catalog right up until the order is placed.
    it 'follows the product on an unplaced draft order' do
      draft = spree_orders(:empty)
      product = spree_products(:shirt)
      line_item = Spree::LineItem.create!(price: 10, order: draft, variant: product.default_variant, quantity: 1)

      product.update!(seller: seller)
      line_item.reload.update!(quantity: 2)

      expect(line_item.reload.seller).to eq(seller)
    end

    # A placed order records who sold each line. The catalog changing hands
    # afterwards must not rewrite that.
    context 'once the order is placed' do
      let(:order) { spree_orders(:placed) }

      it 'keeps the seller it was bought from' do
        line_item = order.line_items.first
        line_item.update_columns(seller_id: seller.id)
        line_item.variant.product.update!(seller: spree_sellers(:newcomer))

        line_item.reload.update!(quantity: 3)

        expect(line_item.reload.seller).to eq(seller)
      end

      it 'keeps a first-party line first-party' do
        line_item = order.line_items.first
        line_item.variant.product.update!(seller: seller)

        line_item.reload.update!(quantity: 2)

        expect(line_item.reload.seller_id).to be_nil
      end
    end
  end

  describe 'fields customers fill in' do
    let(:cart) { spree_carts(:empty) }
    let(:product_type) { Spree::ProductType.create!(name: 'Baseball Cap 1', store: store) }
    let(:product) { spree_products(:shirt).tap { |product| product.update!(product_type: product_type, name: 'Signet ring') } }
    let!(:engraving) do
      Spree::CustomFieldDefinition.create!(
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::LineItem',
        key: 'engraving',
        label: 'Engraving',
        storefront_writable: true,
        store: store,
        namespace: 'custom',
        validations: { max: 12 }
      )
    end
    let(:cart_line) { Spree::LineItem.create!(quantity: 1, price: 10, cart: cart, variant: product.default_variant) }

    before { product_type.product_type_custom_field_definitions.create!(custom_field_definition: engraving, required: true) }

    it "writes a field the product's type lists" do
      cart_line.update!(storefront_custom_field_values: [{ key: 'custom.engraving', value: 'Anna' }])

      expect(cart_line.reload.get_custom_field('custom.engraving').value).to eq('Anna')
    end

    it "checks the field's rules and the product's list, naming the field" do
      cart_line.storefront_custom_field_values = [{ key: 'custom.engraving', value: 'A' * 13 }]
      expect(cart_line.save).to be(false)
      expect(cart_line.errors.full_messages).to include('Engraving is too long (maximum is 12 characters)')

      other_line = Spree::LineItem.create!(variant: spree_variants(:cap), quantity: 1, price: 10, cart: cart)
      other_line.storefront_custom_field_values = [{ key: 'custom.engraving', value: 'Anna' }]
      expect(other_line.save).to be(false)
      expect(other_line.errors.details[:'custom_fields.custom.engraving']).to include(a_hash_including(error: :not_taken_by_product))
      expect(other_line.errors.full_messages.first).to start_with('Engraving is not a field')
    end

    it 'refuses a key that names no field customers fill in by its place in the request' do
      cart_line.storefront_custom_field_values = [{ key: 'custom.unknown', value: 'Anna' }]

      expect(cart_line.save).to be(false)
      expect(cart_line.errors.details[:'custom_fields[0].key']).to include(a_hash_including(error: :not_storefront_writable))
    end

    it 'keeps a line without a required field, which checkout asks for instead' do
      cart_line.storefront_custom_field_values = [{ key: 'custom.engraving', value: '' }]

      expect(cart_line.save).to be(true)
      expect(cart_line.required_storefront_writable_custom_field_definitions.map(&:full_key)).to eq(['custom.engraving'])
    end

    it 'compares what a shopper sends with what a line holds, as stored' do
      cart_line.set_custom_field(engraving, 'Anna')

      expect(described_class.storefront_custom_field_signature_for(product, [{ key: 'custom.engraving', value: ' Anna ' }])).
        to eq(cart_line.reload.storefront_custom_field_signature)
      expect(described_class.storefront_custom_field_signature_for(product, [{ key: 'custom.engraving', value: '' }])).to eq({})
    end

    it 'copies the values of each line onto its copy in one insert' do
      cart_line.set_custom_field(engraving, 'Anna')
      order_line = Spree::LineItem.create!(order: spree_orders(:empty), quantity: 1, price: 10, variant: product.default_variant)

      expect { described_class.copy_custom_fields!(described_class, { cart_line.id => order_line.id }) }.to change(Spree::CustomField, :count).by(1)
      expect(order_line.reload.get_custom_field('custom.engraving').value).to eq('Anna')
    end

    it "checks stock over the cart's lines of the variant" do
      cart_line.update!(quantity: 2)
      sibling = Spree::LineItem.create!(price: 10, cart: cart, variant: product.default_variant, quantity: 3)

      expect(sibling.reload.sibling_variant_quantity).to eq(2)
      expect(order.line_items.first.sibling_variant_quantity).to eq(0)
    end
  end

  describe 'external references' do
    let(:other_store) { spree_stores(:other) }
    let(:record) do
      order = Spree::Order.create!(store: other_store, email: 'buyer@example.com', currency: 'USD')
      variant = spree_variants(:elsewhere).tap { |variant| variant.update!(track_inventory: false) }
      order.line_items.create!(variant: variant, quantity: 1, price: 10)
    end

    it_behaves_like 'files external references under its store'
  end
end
