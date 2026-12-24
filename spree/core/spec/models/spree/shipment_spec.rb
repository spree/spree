require 'spec_helper'

describe Spree::Fulfillment, type: :model do
  use_record_fixtures

  let(:new_record) { Spree::Fulfillment.new(order: spree_orders(:empty), stock_location: spree_stock_locations(:warehouse)) }

  it_behaves_like 'lifecycle events'

  let(:inventory_units) { [spree_fulfillment_items(:draft), spree_fulfillment_items(:placed)] }
  let(:variant) { line_item.variant }
  let!(:line_item) { spree_line_items(:unpacked) }
  let(:shipment) do
    spree_fulfillments(:empty_parcel).tap do |shipment|
      shipment.update_columns(number: 'H21265865494', cost: 1)
      allow(shipment).to receive_messages order: order
      allow(shipment).to receive_messages(delivery_method: shipping_method, shipping_method: shipping_method)
    end
  end
  let(:shipping_method) { spree_delivery_methods(:ups) }
  let!(:order) { spree_orders(:empty) }
  let(:store) { @default_store }

  before do
    allow(order).to receive_messages(backordered?: false, canceled?: false, can_ship?: true, paid?: false, touch_later: false)
  end

  let(:digital_delivery_method) do
    Spree::DeliveryMethod.create!(
      name: 'Download',
      fulfillment_provider: 'Spree::FulfillmentProvider::Digital',
      delivery_profile: Spree::DeliveryProfiles::Digital.find_or_create_by!(store: store, name: 'Digital'),
      calculator: Spree::Calculator::Shipping::DigitalDelivery.new(preferred_amount: 0)
    )
  end

  let(:free_shipping_promotion) do
    Spree::Promotion.create!(name: 'Free Shipping', code: 'freeship', kind: :coupon_code, starts_at: 1.hour.ago).tap do |promotion|
      Spree::Promotion::Actions::FreeShipping.create!(promotion: promotion)
    end
  end

  # A fulfillment with everything in the order.
  def fulfill(order)
    Spree::Fulfillment.create!(order: order, stock_location: spree_stock_locations(:warehouse)).tap do |fulfillment|
      order.line_items.reload.each do |line_item|
        fulfillment.fulfillment_items.create!(
          order: order, line_item: line_item, variant: line_item.variant, quantity: line_item.quantity
        )
      end
    end
  end

  it_behaves_like 'metadata'

  describe '#digital?' do
    it 'returns true if the delivery method is digital' do
      shipment.delivery_method.fulfillment_provider = 'Spree::FulfillmentProvider::Digital'
      expect(shipment.digital?).to eq(true)
    end

    it 'returns false if the delivery method is not digital' do
      expect(shipment.digital?).to eq(false)
    end

    context 'when shipping method is nil' do
      let(:shipping_method) { nil }

      it 'returns false if shipping method is nil' do
        expect(shipment.digital?).to eq(false)
      end
    end
  end

  describe '#fulfillment_type' do
    let(:fulfillment) { spree_fulfillments(:empty_parcel) }

    def choose(delivery_method)
      fulfillment.delivery_rates.destroy_all
      fulfillment.add_delivery_method(delivery_method, true)
      fulfillment.reload
    end

    it 'reads the kind from the selected delivery method' do
      { Spree::DeliveryMethod.create!(
        name: 'Store pickup 1',
        fulfillment_provider: 'Spree::FulfillmentProvider::Pickup',
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 0)
      ) => 'pickup', Spree::DeliveryMethod.create!(
        name: 'Parcel locker 1',
        fulfillment_provider: 'Spree::FulfillmentProvider::PickupPoint',
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 0)
      ) => 'pickup_point',
        digital_delivery_method => 'digital', spree_delivery_methods(:ups) => 'shipping' }.each do |delivery_method, kind|
        expect(choose(delivery_method).fulfillment_type).to eq(kind), delivery_method.name
      end
    end

    it 'follows a change of rate over the stored kind' do
      fulfillment.update_columns(fulfillment_type: 'shipping')

      expect(choose(Spree::DeliveryMethod.create!(
                      name: 'Store pickup 2',
                      fulfillment_provider: 'Spree::FulfillmentProvider::Pickup',
                      calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 0)
                    )).fulfillment_type).to eq('pickup')
    end

    it 'ignores a rate that was not selected' do
      choose(spree_delivery_methods(:ups))
      fulfillment.add_delivery_method(Spree::DeliveryMethod.create!(
                                        name: 'Store pickup 3',
                                        fulfillment_provider: 'Spree::FulfillmentProvider::Pickup',
                                        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 0)
                                      ))

      expect(fulfillment.reload.fulfillment_type).to eq('shipping')
    end

    it 'keeps the stored kind over an offered rate when none is selected' do
      choose(Spree::DeliveryMethod.create!(
               name: 'Store pickup 4',
               fulfillment_provider: 'Spree::FulfillmentProvider::Pickup',
               calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 0)
             ))
      fulfillment.delivery_rates.update_all(selected: false)
      fulfillment.update_columns(fulfillment_type: 'shipping')

      expect(fulfillment.reload.fulfillment_type).to eq('shipping')
    end

    it 'falls back to digital or shipping when none is selected and no kind is stored' do
      choose(digital_delivery_method)
      fulfillment.delivery_rates.update_all(selected: false)
      fulfillment.update_columns(fulfillment_type: nil)
      expect(fulfillment.reload.fulfillment_type).to eq('digital')

      choose(Spree::DeliveryMethod.create!(
               name: 'Store pickup 5',
               fulfillment_provider: 'Spree::FulfillmentProvider::Pickup',
               calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 0)
             ))
      fulfillment.delivery_rates.update_all(selected: false)
      fulfillment.update_columns(fulfillment_type: nil)
      expect(fulfillment.reload.fulfillment_type).to eq('shipping')
    end

    it 'falls back to the stored kind, then shipping, without a delivery method' do
      fulfillment.delivery_rates.destroy_all
      expect(fulfillment.reload.fulfillment_type).to eq('shipping')

      fulfillment.update_columns(fulfillment_type: 'digital')
      expect(fulfillment.fulfillment_type).to eq('digital')
    end
  end

  describe '#pickup_location' do
    let(:order) { spree_orders(:ready_to_ship) }
    let(:fulfillment) { order.fulfillments.first }
    let(:counter) do
      Spree::StockLocation.create!(
        name: 'Location 1',
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        pickup_enabled: true,
        pickup_stock_policy: 'any'
      )
    end

    before do
      fulfillment.delivery_rates.destroy_all
      fulfillment.add_delivery_method(Spree::DeliveryMethod.create!(
                                        name: 'Store pickup 6',
                                        fulfillment_provider: 'Spree::FulfillmentProvider::Pickup',
                                        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 0)
                                      ), true)
      fulfillment.stock_location.update!(pickup_enabled: false)
    end

    it 'is the counter the customer chose, over a warehouse that ships to it' do
      order.update_columns(preferred_stock_location_id: counter.id)

      expect(fulfillment.reload.pickup_location).to eq(counter)
    end

    it 'is the origin when none was chosen and the origin is a pickup counter' do
      fulfillment.stock_location.update!(pickup_enabled: true)

      expect(fulfillment.reload.pickup_location).to eq(fulfillment.stock_location)
    end

    it 'is nil when none was chosen and the origin does not offer pickup' do
      expect(fulfillment.reload.pickup_location).to be_nil
    end

    it 'is nil for a delivery that is not a pickup' do
      order.update_columns(preferred_stock_location_id: counter.id)
      fulfillment.delivery_rates.destroy_all
      fulfillment.add_delivery_method(spree_delivery_methods(:ups), true)

      expect(fulfillment.reload.pickup_location).to be_nil
    end
  end

  describe '#pickup_address' do
    let(:order) { spree_orders(:ready_to_ship) }
    let(:fulfillment) { order.fulfillments.first }
    let(:counter) do
      Spree::StockLocation.create!(
        name: 'Location 2',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        pickup_enabled: true,
        address1: '400 Broad St',
        city: 'Seattle',
        state_code: 'WA',
        zipcode: '98109',
        country_code: 'US'
      )
    end

    before do
      fulfillment.delivery_rates.destroy_all
      fulfillment.add_delivery_method(Spree::DeliveryMethod.create!(
                                        name: 'Store pickup 7',
                                        fulfillment_provider: 'Spree::FulfillmentProvider::Pickup',
                                        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 0)
                                      ), true)
      order.update_columns(preferred_stock_location_id: counter.id)
    end

    it "is the counter's address" do
      expect(fulfillment.reload.pickup_address).to have_attributes(address1: '400 Broad St', city: 'Seattle',
                                                                   state_code: 'WA', zipcode: '98109')
    end

    # A counter with no street would tax the sale at a guess.
    it 'is nil when the counter has no address' do
      counter.update_columns(address1: nil)

      expect(fulfillment.reload.pickup_address).to be_nil
    end

    it 'is nil for a delivery that is not a pickup' do
      fulfillment.delivery_rates.destroy_all
      fulfillment.add_delivery_method(spree_delivery_methods(:ups), true)

      expect(fulfillment.reload.pickup_address).to be_nil
    end
  end

  describe '#name' do
    it 'returns the shipment number and shipping method name' do
      expect(shipment.name).to eq('H21265865494 UPS')
    end
  end

  describe '#partial?' do
    subject { shipment.partial? }

    let(:shipment) { fulfill(order) }

    let!(:line_item) { Spree::LineItem.create!(price: 10, quantity: 5, order: order, variant: spree_variants(:shirt)) }
    let(:order) { spree_orders(:empty) }

    context 'when all products are included in the shipment' do
      it { is_expected.to be(false) }
    end

    context 'when not all products are included in the shipment' do
      before do
        shipment.inventory_units.first.update!(quantity: 3)
      end

      it { is_expected.to be(true) }
    end
  end

  it 'is backordered if one if its inventory_units is backordered' do
    allow(inventory_units.first).to receive_messages backordered?: true
    allow(shipment).to receive_messages(fulfillment_items: inventory_units)
    expect(shipment).to be_backordered
  end

  describe 'status' do
    # The payment-derived pending/ready split is gone: whether the order is
    # paid is asked when someone tries to hand the goods over, not baked into
    # the fulfillment's own status where a refund could move it backwards.
    it 'does not change when the order is unpaid' do
      shipment
      allow(order).to receive_messages(paid?: false)

      expect { order.update_statuses! }.not_to change { shipment.reload.status }
    end
  end

  # Cancellation is final for a fulfillment, as it is for an order: the
  # record stays as the history of an attempt that was called off, and the
  # goods go out again on a new fulfillment, never on this one.
  describe '#can_fulfill?' do
    it 'is false once canceled' do
      shipment.update!(status: 'canceled')

      expect(shipment.can_fulfill?).to be false
    end
  end

  # The guards are stated negatively — anything not yet handed over can be
  # fulfilled or canceled — precisely so a status an extension inserts before
  # `fulfilled` works with the core workflows out of the box.
  describe 'an added custom status' do
    around do |example|
      original = Spree::Fulfillment.statuses
      Spree::Fulfillment.add_status('in_production', after: 'unfulfilled')
      example.run
    ensure
      Spree::Fulfillment.statuses = original
    end

    it 'is valid, with a predicate and a scope' do
      shipment.status = 'in_production'

      expect(shipment).to be_valid
      expect(shipment).to be_in_production
      expect(Spree::Fulfillment.statuses).to include('in_production')
    end

    it 'can still be handed over' do
      shipment.update!(status: 'in_production')

      expect(shipment.can_fulfill?).to be true
    end

    it 'can still be recalled' do
      shipment.update!(status: 'in_production')

      expect(shipment.can_cancel?).to be true
    end

    it 'cannot skip straight to confirmed receipt' do
      shipment.update!(status: 'in_production')

      expect(shipment.can_mark_delivered?).to be false
    end
  end

  # The carrier axis lives on Spree::Delivery; the fulfillment only ever
  # summarizes its primary delivery.
  describe 'tracking summary' do
    it 'reads the primary delivery' do
      shipment.deliveries.destroy_all
      first = Spree::Delivery.create!(
        owner: shipment,
        tracking_number: 'FIRST-1',
        tracking_url: 'https://t.example/1',
        created_at: 1.day.ago
      )
      Spree::Delivery.create!(owner: shipment, tracking_number: 'SECOND-2')

      expect(shipment.reload.primary_delivery).to eq(first)
      expect(shipment.tracking).to eq('FIRST-1')
      expect(shipment.tracking_url).to eq('https://t.example/1')
      expect(shipment).to be_tracked
    end

    it 'is nil without a delivery' do
      shipment.deliveries.destroy_all

      expect(shipment.reload.tracking).to be_nil
      expect(shipment.tracking_url).to be_nil
      expect(shipment).not_to be_tracked
    end
  end

  context 'display_amount' do
    it 'retuns a Spree::Money' do
      allow(shipment).to receive(:cost).and_return(21.22)
      expect(shipment.display_amount).to eq(Spree::Money.new(21.22))
    end
  end

  context 'display_final_price' do
    it 'retuns a Spree::Money' do
      allow(shipment).to receive(:final_price).and_return(21.22)
      expect(shipment.display_final_price).to eq(Spree::Money.new(21.22))
    end
  end

  context 'display_item_cost' do
    it 'retuns a Spree::Money' do
      allow(shipment).to receive(:item_cost).and_return(21.22)
      expect(shipment.display_item_cost).to eq(Spree::Money.new(21.22))
    end
  end

  describe '#item_cost' do
    def create_shipment(order, stock_location)
      order.shipments.create(stock_location_id: stock_location.id).inventory_units.create(
        order_id: order.id,
        variant_id: order.line_items.first.variant_id,
        line_item_id: order.line_items.first.id
      )
    end

    it 'equals shipment line items amount with tax' do
      order = spree_orders(:unpacked)
      order.line_items.first.update_columns(quantity: 2)

      stock_location = spree_stock_locations(:warehouse)

      create_shipment(order, stock_location)
      create_shipment(order, stock_location)

      # 10% additional tax on the 20.00 line
      order.line_items.first.update_columns(adjustment_total: 2.0, additional_tax_total: 2.0)

      expect(order.fulfillments.first.item_cost).to eq(11.0)
      expect(order.shipments.last.item_cost).to eq(11.0)
    end

    it 'equals line items final amount with tax' do
      shipment = spree_fulfillments(:draft)
      shipment.fulfillment_items.first.update_columns(quantity: 2)
      shipment.order.line_items.first.update_columns(quantity: 2, adjustment_total: 2.0, additional_tax_total: 2.0)
      # update_columns writes behind the loaded associations, so the manifest
      # has to re-read the line items to see the tax.
      expect(shipment.reload.item_cost).to eq(22.0)
    end
  end

  describe '#item_quantity' do
    it 'returns the sum of all manifest quantities with multiple quantities per line_item' do
      order = spree_orders(:empty)
      variant1 = spree_variants(:shirt)
      variant2 = spree_variants(:cap)
      Spree::LineItem.create!(price: 10, order: order, variant: variant1, quantity: 3)
      Spree::LineItem.create!(price: 10, order: order, variant: variant2, quantity: 2)
      shipment = fulfill(order)
      expect(shipment.item_quantity).to eq(5)
    end

    it 'returns the sum of all manifest quantities with single quantity per line_item' do
      order = spree_orders(:empty)
      variant1 = spree_variants(:shirt)
      variant2 = spree_variants(:cap)
      Spree::LineItem.create!(price: 10, order: order, variant: variant1, quantity: 1)
      Spree::LineItem.create!(price: 10, order: order, variant: variant2, quantity: 1)
      shipment = fulfill(order)
      expect(shipment.item_quantity).to eq(2)
    end

    it 'returns only the sum of items in the specific shipment, not in other shipments' do
      order = spree_orders(:empty)
      variant1 = spree_variants(:shirt)
      variant2 = spree_variants(:cap)
      line_item1 = Spree::LineItem.create!(price: 10, order: order, variant: variant1, quantity: 2)
      line_item2 = Spree::LineItem.create!(price: 10, order: order, variant: variant2, quantity: 4)

      # First shipment for line_item1
      shipment1 = fulfill(order)
      shipment1.inventory_units.delete_all
      shipment1.set_up_inventory('on_hand', variant1, order, line_item1, 2)

      # Second shipment for line_item2
      shipment2 = fulfill(order)
      shipment2.inventory_units.delete_all
      shipment2.set_up_inventory('on_hand', variant2, order, line_item2, 4)

      expect(shipment1.item_quantity).to eq(2)
      expect(shipment2.item_quantity).to eq(4)
    end

    it 'returns 0 if there are no items in the shipment' do
      shipment = spree_fulfillments(:empty_parcel)
      expect(shipment.item_quantity).to eq(0)
    end
  end

  describe '#item_weight' do
    it 'equals line items weight' do
      order = spree_orders(:empty)
      variant = spree_variants(:large_mug)
      Spree::LineItem.create!(price: 10, order: order, variant: variant, quantity: 2)
      shipment = fulfill(order)
      expect(shipment.item_weight).to eq(20.0)
    end
  end

  describe '#weight_unit' do
    it 'equals line items weight unit' do
      order = spree_orders(:empty)
      variant = spree_variants(:large_mug)
      variant.update_columns(weight_unit: 'kg')
      Spree::LineItem.create!(price: 10, order: order, variant: variant, quantity: 2)
      shipment = fulfill(order)
      expect(shipment.weight_unit).to eq('kg')
    end
  end

  it '#discounted_cost' do
    shipment = spree_fulfillments(:empty_parcel)
    shipment.cost = 10
    shipment.promo_total = -1
    expect(shipment.discounted_cost).to eq(9)
  end

  describe '#taxable_basis' do
    let(:shipment) { spree_fulfillments(:empty_parcel).tap { |s| s.cost = 10 } }

    it 'is the discounted cost' do
      shipment.promo_total = -1
      expect(shipment.taxable_basis).to eq(9)
    end

    it 'never goes below zero when discounts exceed the cost' do
      shipment.promo_total = -15
      expect(shipment.taxable_basis).to eq(0)
    end
  end

  it '#tax_total with included taxes' do
    shipment = Spree::Fulfillment.new
    expect(shipment.tax_total).to eq(0)
    shipment.included_tax_total = 10
    expect(shipment.tax_total).to eq(10)
  end

  it '#tax_total with additional taxes' do
    shipment = Spree::Fulfillment.new
    expect(shipment.tax_total).to eq(0)
    shipment.additional_tax_total = 10
    expect(shipment.tax_total).to eq(10)
  end

  it '#final_price' do
    shipment = Spree::Fulfillment.new
    shipment.cost = 10
    shipment.adjustment_total = -2
    shipment.included_tax_total = 1
    expect(shipment.final_price).to eq(8)
  end

  describe '#free?' do
    let!(:order) { shipment.order }
    let!(:shipment) { spree_fulfillments(:empty_parcel).tap { |s| s.update_columns(cost: 10) } }

    it 'returns true if final_price is equal to 0' do
      shipment.adjustment_total = -10
      expect(shipment.free?).to eq(true)
    end

    it 'returns when Free Shipping promotion is applied' do
      order.coupon_code = free_shipping_promotion.code
      Spree::PromotionHandler::Coupon.new(order).apply
      expect(order.promotions).to include(free_shipping_promotion)
      expect(shipment.free?).to eq(true)
    end
  end

  describe '#with_free_shipping_promotion?' do
    let!(:order) { shipment.order }
    let!(:shipment) { spree_fulfillments(:empty_parcel).tap { |s| s.update_columns(cost: 10) } }

    it 'returns true when Free Shipping promotion is applied' do
      order.coupon_code = free_shipping_promotion.code
      Spree::PromotionHandler::Coupon.new(order).apply
      expect(order.promotions).to include(free_shipping_promotion)
      expect(shipment.with_free_shipping_promotion?).to eq(true)
    end

    it 'returns false otherwise' do
      expect(shipment.with_free_shipping_promotion?).to eq(false)
    end
  end

  describe '#store' do
    let(:store) { @default_store }
    let!(:order) { spree_orders(:empty_parcel) }
    let!(:shipment) { spree_fulfillments(:empty_parcel) }

    it 'return order store' do
      expect(shipment.store).to eq(store)
    end
  end

  describe '#currency' do
    let!(:order) { shipment.order.tap { |o| o.update_columns(currency: 'EUR') } }
    let!(:shipment) { spree_fulfillments(:empty_parcel) }

    it 'return order currency' do
      expect(shipment.currency).to eq('EUR')
    end
  end

  context 'manifest' do
    let(:order) { Spree::Order.create }
    let(:variant) { spree_variants(:large_mug) }
    let!(:line_item) { Spree::Orders::AddItem.call(order: order, variant: variant).value }
    let!(:shipment) { order.rebuild_fulfillments!.first }

    it 'returns variant expected' do
      expect(shipment.manifest.first.variant).to eq variant
    end

    context 'variant was removed' do
      before { variant.destroy }

      it 'still returns variant expected' do
        expect(shipment.manifest.first.variant).to eq variant
      end
    end

    context 'when an inventory unit has no associated line item' do
      let(:other_variant) { spree_variants(:cap) }

      before do
        # Simulate an orphaned inventory unit (e.g. line item deleted directly
        # in the DB or via an out-of-band script). Bypass validations so the
        # spec stays valid even if InventoryUnit gains a presence validation
        # on line_item later.
        orphan = shipment.inventory_units.build(
          state: 'on_hand',
          variant: other_variant,
          order: order,
          line_item: nil,
          quantity: 1
        )
        orphan.save(validate: false)
      end

      it 'skips the orphaned inventory unit instead of raising' do
        expect { shipment.manifest }.not_to raise_error

        manifest = shipment.manifest
        expect(manifest.length).to eq(1)
        expect(manifest.first.variant).to eq(variant)
        expect(manifest.first.line_item).to eq(line_item)
      end
    end
  end

  describe '#can_get_rates?' do
    let(:digital_product) do
      Spree::Product.create!(
        name: 'Ebook 1',
        sku: 'EBOOK-1',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        track_inventory: false,
        delivery_profile: Spree::DeliveryProfiles::Digital.find_or_create_by!(store: @default_store, name: 'Digital')
      )
    end
    let(:digital_line_item) do
      Spree::LineItem.create!(
        order: spree_orders(:empty),
        quantity: 1,
        price: 10,
        variant: Spree::Variant.create!(sku: 'SKU-1', prices: [{ currency: 'USD', amount: 19.99 }], product: digital_product)
      )
    end

    it 'returns true if order is digital and it does not have a ship address' do
      order.ship_address = nil
      order.line_items = [digital_line_item]
      order.recalculate_totals!
      expect(order.digital?).to eq(true)
      expect(shipment.send(:can_get_rates?)).to be_truthy
    end

    it 'returns false if order has physical items and no ship address' do
      order.ship_address = nil
      Spree::LineItem.create!(quantity: 1, price: 10, order: order, variant: spree_variants(:shirt))
      order.line_items.reload

      expect(order.digital?).to eq(false)
      expect(shipment.send(:can_get_rates?)).to be_falsey
    end

    it 'returns false when order\'s ship address is not valid' do
      order.ship_address = Spree::Address.new(
        first_name: 'John',
        last_name: 'Doe',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        address1: nil
      )
      Spree::LineItem.create!(quantity: 1, price: 10, order: order, variant: spree_variants(:shirt))
      order.line_items.reload

      expect(order.digital?).to eq(false)
      expect(shipment.send(:can_get_rates?)).to be_falsey
    end

    it 'returns true when order\'s ship address is valid' do
      order.ship_address = Spree::Address.new(
        first_name: 'John',
        last_name: 'Doe',
        address1: '2 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199'
      )
      Spree::LineItem.create!(quantity: 1, price: 10, order: order, variant: spree_variants(:shirt))
      order.line_items.reload

      expect(order.digital?).to eq(false)
      expect(shipment.send(:can_get_rates?)).to be_truthy
    end
  end

  context 'shipping_rates' do
    let(:shipment) { spree_fulfillments(:empty_parcel) }
    let(:shipping_method1) { spree_delivery_methods(:ups) }
    let(:shipping_method2) { spree_delivery_methods(:fedex) }
    let(:shipping_rates) do
      [
        Spree::DeliveryRate.new(shipping_method: shipping_method1, cost: 10.00, selected: true),
        Spree::DeliveryRate.new(shipping_method: shipping_method2, cost: 20.00)
      ]
    end

    it 'returns the delivery method from the selected rate' do
      shipment.shipping_rates.delete_all
      shipment.shipping_rates.create shipping_method: shipping_method1, cost: 10.00, selected: true
      expect(shipment.delivery_method).to eq shipping_method1
    end

    context 'carry_over_selection' do
      let(:digital_method) { spree_delivery_methods(:dhl) }

      def proposal(*rates)
        Spree::Fulfillment.new(delivery_rates: rates.map { |method, cost, selected| Spree::DeliveryRate.new(delivery_method: method, cost: cost, selected: selected) })
      end

      # One stock location can ship a digital item and a physical one as two
      # proposals, each with its own choice to keep.
      it 'gives each proposal the earlier choice it is quoted for' do
        physical = proposal([shipping_method1, 10, true], [shipping_method2, 20, false])
        digital = proposal([digital_method, 0, true])
        candidates = [Spree::DeliveryRate.new(delivery_method: digital_method, cost: 0),
                      Spree::DeliveryRate.new(delivery_method: shipping_method2, cost: 20)]

        physical.carry_over_selection(candidates)
        digital.carry_over_selection(candidates)

        expect(physical.delivery_rates.find(&:selected).delivery_method).to eq(shipping_method2)
        expect(physical.cost).to eq(20)
        expect(digital.delivery_rates.find(&:selected).delivery_method).to eq(digital_method)
        expect(candidates).to be_empty
      end

      it 'prices the default rate when no earlier choice fits' do
        physical = proposal([shipping_method1, 10, true], [shipping_method2, 20, false])

        physical.carry_over_selection([])

        expect(physical.delivery_rates.find(&:selected).delivery_method).to eq(shipping_method1)
        expect(physical.cost).to eq(10)
      end
    end

    context 'refresh_rates' do
      let(:mock_estimator) { double('estimator', delivery_rates: shipping_rates) }

      before { allow(shipment).to receive(:can_get_rates?).and_return(true) }

      it 'requests new rates, and maintain shipping_method selection' do
        expect(Spree::Stock::Estimator).to receive(:new).with(shipment.order).and_return(mock_estimator)
        allow(shipment).to receive_messages(delivery_method: shipping_method2)

        expect(shipment.refresh_rates).to eq(shipping_rates)
        expect(shipment.reload.selected_shipping_rate.shipping_method_id).to eq(shipping_method2.id)
      end

      it 'handles no shipping_method selection' do
        expect(Spree::Stock::Estimator).to receive(:new).with(shipment.order).and_return(mock_estimator)
        allow(shipment).to receive_messages(delivery_method: nil)
        expect(shipment.refresh_rates).to eq(shipping_rates)
        expect(shipment.reload.selected_shipping_rate).not_to be_nil
      end

      # The previously chosen method can drop out of the new quote (audience
      # change, eligibility rule, zone edit). The fulfillment must fall back to
      # the estimator's own pick rather than end up with nothing selected.
      it 'falls back to the estimator default when the original method is no longer quoted' do
        dropped_method = spree_delivery_methods(:dhl)
        expect(Spree::Stock::Estimator).to receive(:new).with(shipment.order).and_return(mock_estimator)
        allow(shipment).to receive_messages(delivery_method: dropped_method)

        shipment.refresh_rates

        expect(shipment.reload.selected_shipping_rate).not_to be_nil
        expect(shipment.selected_shipping_rate.shipping_method_id).to eq(shipping_method1.id)
      end

      # A carrier method yields one rate per service, so re-quoting must keep
      # the customer's chosen SERVICE, not just any rate from the same method.
      it 'keeps the previously selected carrier service across a re-quote' do
        shipment.shipping_rates.delete_all
        shipment.delivery_rates.create!(delivery_method: shipping_method1, cost: 9.40,
                                        carrier: 'UPS', service_level: 'Ground', name: 'UPS Ground')
        shipment.delivery_rates.create!(delivery_method: shipping_method1, cost: 28.10, selected: true,
                                        carrier: 'UPS', service_level: 'NextDayAir', name: 'UPS NextDayAir')

        fresh_ground = Spree::DeliveryRate.new(delivery_method: shipping_method1, cost: 9.90,
                                               carrier: 'UPS', service_level: 'Ground', name: 'UPS Ground')
        fresh_express = Spree::DeliveryRate.new(delivery_method: shipping_method1, cost: 29.00,
                                                carrier: 'UPS', service_level: 'NextDayAir', name: 'UPS NextDayAir')
        fresh_estimator = double('estimator', delivery_rates: [fresh_ground, fresh_express])
        expect(Spree::Stock::Estimator).to receive(:new).with(shipment.order).and_return(fresh_estimator)
        allow(shipment).to receive_messages(delivery_method: shipping_method1)

        shipment.refresh_rates

        selected = shipment.reload.selected_delivery_rate
        expect(selected.service_level).to eq('NextDayAir')
        expect(selected.cost).to eq(29.00)
      end

      it 'does not refresh if shipment is shipped' do
        expect(Spree::Stock::Estimator).not_to receive(:new)
        shipment.shipping_rates.delete_all
        allow(shipment).to receive_messages(fulfilled?: true)
        expect(shipment.refresh_rates).to eq([])
      end

      it "can't get rates without a shipping address" do
        shipment.order.ship_address = nil
        expect(shipment.refresh_rates).to eq([])
      end

      context 'to_package' do
        let(:inventory_units) do
          [Spree::FulfillmentItem.new(
            order: spree_orders(:empty),
            fulfillment: spree_fulfillments(:empty_parcel),
            quantity: 1,
            status: 'on_hand',
            line_item: line_item,
            variant: variant,
            state: 'on_hand'
          ),
           Spree::FulfillmentItem.new(
             order: spree_orders(:empty),
             fulfillment: spree_fulfillments(:empty_parcel),
             quantity: 1,
             line_item: line_item,
             variant: variant,
             state: 'backordered'
           )]
        end

        before do
          allow(shipment).to receive(:fulfillment_items) { inventory_units }
          allow(inventory_units).to receive_message_chain(:includes, :joins).and_return inventory_units
        end

        it 'uses symbols for states when adding contents to package' do
          package = shipment.to_package
          expect(package.on_hand.count).to eq 1
          expect(package.backordered.count).to eq 1
        end
      end
    end
  end

  describe '#update!' do
    it 'no longer recomputes the status from the order' do
      shipment.update_column(:status, 'fulfilled')
      allow(Spree::Deprecation).to receive(:warn)

      expect { shipment.update!(order) }.not_to change { shipment.reload.status }
    end
  end

  context 'when order is completed' do
    before do
      allow(order).to receive_messages completed?: true
      allow(order).to receive_messages canceled?: false
    end

    context 'with inventory tracking' do
      before { stub_store_preferences(track_inventory_levels: true) }

      it 'validates with inventory' do
        shipment.inventory_units = [spree_fulfillment_items(:draft)]
        expect(shipment.valid?).to be true
      end
    end

    context 'without inventory tracking' do
      before { stub_store_preferences(track_inventory_levels: false) }

      it 'validates with no inventory' do
        expect(shipment.valid?).to be true
      end
    end
  end

  describe '#cancel' do
    let(:inventory_unit) { spree_fulfillment_items(:draft).tap { |item| item.update!(line_item: line_item, variant: variant) } }

    # Withdrawing the promise belongs to Spree::Fulfillments::Cancel now; the
    # deprecated shell is all that survives on the model. Covered by
    # spec/workflows/spree/fulfillments/cancel_spec.rb.
    it 'releases the items through the deprecated shell' do
      allow(shipment).to receive(:fulfillment_items).and_return([inventory_unit])
      allow(shipment).to receive(:provider).and_return(instance_double(Spree::FulfillmentProvider::Manual, cancel_fulfillment: true))
      # Only a promise the fulfillment actually holds can be withdrawn.
      allow(shipment).to receive(:allocated_quantities).and_return(variant.id => 1)
      shipment.stock_location = spree_stock_locations(:shop)
      expect(shipment.stock_location).to receive(:release).with(variant, 1, shipment)
      expect(Spree::Deprecation).to receive(:warn).with(/after_cancel is deprecated/)
      shipment.after_cancel
    end

    it 'withdraws nothing through the shell when it holds no promise' do
      allow(shipment).to receive(:fulfillment_items).and_return([inventory_unit])
      allow(shipment).to receive(:provider).and_return(instance_double(Spree::FulfillmentProvider::Manual, cancel_fulfillment: true))
      shipment.stock_location = spree_stock_locations(:shop)
      expect(shipment.stock_location).not_to receive(:release)
      Spree::Deprecation.silence { shipment.after_cancel }
    end

    context 'with backordered inventory units' do
      let(:order) { spree_orders(:empty) }
      let(:variant) { spree_variants(:large_mug) }
      let(:other_order) { spree_orders(:other_empty) }

      before do
        Spree::Orders::AddItem.call(order: order, variant: variant)
        order.rebuild_fulfillments!

        Spree::Orders::AddItem.call(order: other_order, variant: variant)
        other_order.rebuild_fulfillments!
      end

      it "doesn't fill backorders when restocking inventory units" do
        shipment = order.fulfillments.first
        expect(shipment.inventory_units.count).to eq 1
        expect(shipment.inventory_units.first).to be_backordered

        other_shipment = other_order.fulfillments.first
        expect(other_shipment.inventory_units.count).to eq 1
        expect(other_shipment.inventory_units.first).to be_backordered

        expect do
          Spree.fulfillment_cancel_workflow.call(fulfillment: shipment)
        end.not_to change { other_shipment.inventory_units.first.state }
      end
    end
  end

  describe '#ship' do
    context 'from unfulfilled' do
      let(:paid_order) { spree_orders(:ready_to_ship) }
      let(:fulfillment) { paid_order.fulfillments.first }

      before do
        # A placed order's goods were on the shelf when it was placed; the
        # fixture never puts them there, and a dispatch the shelf cannot
        # cover is refused unless it is forced.
        fulfillment.manifest.each do |item|
          fulfillment.stock_location.stock_level_or_create(item.variant).update_column(:count_on_hand, 10)
        end
      end

      it 'updates fulfilled_at timestamp' do
        Spree.fulfillment_fulfill_workflow.call(fulfillment: fulfillment)

        expect(fulfillment.reload.fulfilled_at).not_to be_nil
      end
    end
  end

  context 'updates cost when selected shipping rate is present' do
    let(:shipment) { spree_fulfillments(:empty_parcel) }

    before { allow(shipment).to receive_message_chain :selected_delivery_rate, cost: 5 }

    it 'updates shipment totals' do
      shipment.update_amounts
      expect(shipment.reload.cost).to eq(5)
    end

    it 'leaves typed adjustment columns to the order recalculation' do
      Spree::Fee.create!(kind: 'handling', order: shipment.order, fulfillment: shipment, label: 'Additional', amount: 5)
      shipment.order.recalculate_totals!
      expect(shipment.reload.adjustment_total).to eq(5)
    end
  end

  context 'changes shipping rate via general update' do
    let(:order) do
      Spree::Order.create(
        payment_total: 100, payment_state: 'paid', total: 100, item_total: 100
      )
    end

    let(:shipment) { Spree::Fulfillment.create order_id: order.id, stock_location: spree_stock_locations(:warehouse) }

    let(:shipping_rate) do
      Spree::DeliveryRate.create shipment_id: shipment.id, cost: 10,
                                 delivery_method: spree_delivery_methods(:ups)
    end

    before do
      Spree::Fulfillments::Update.call(fulfillment: shipment, fulfillment_attributes: { selected_shipping_rate_id: shipping_rate.id })
    end

    it 'updates everything around order shipment total and state' do
      expect(shipment.cost.to_f).to eq 10
      expect(shipment.state).to eq 'unfulfilled'
      # The full recalculation derives item_total from real line items
      # (fabricated column values don't survive it) and statuses come from
      # the payment records via UpdateStatuses.
      expect(shipment.order.total.to_f).to eq(shipment.order.item_total.to_f + 10)
      expect(shipment.order.payment_status).to eq('none')
    end
  end

  describe '#selected_shipping_rate_id=' do
    let(:order) { spree_orders(:draft) }
    let(:shipment) { order.fulfillments.first }
    let(:shipping_method_1) { spree_delivery_methods(:ups) }
    let(:shipping_method_2) { spree_delivery_methods(:fedex) }

    before do
      shipment.shipping_rates.delete_all
      Spree::DeliveryRate.create!(fulfillment: shipment, delivery_method: shipping_method_1, cost: 10, selected: true)
      Spree::DeliveryRate.create!(fulfillment: shipment, delivery_method: shipping_method_2, cost: 20, selected: false)
      shipment.reload
      order.set_fulfillments_cost
    end

    it 'updates order totals when a different shipping rate is selected' do
      expect(order.delivery_total).to eq(10)

      # Select the more expensive shipping rate
      shipping_rate_2 = shipment.shipping_rates.find_by(shipping_method: shipping_method_2)
      shipment.selected_shipping_rate_id = shipping_rate_2.id

      order.reload
      expect(order.delivery_total).to eq(20)
    end

    it 'updates the shipment cost to match the selected shipping rate' do
      shipping_rate_2 = shipment.shipping_rates.find_by(shipping_method: shipping_method_2)
      shipment.selected_shipping_rate_id = shipping_rate_2.id

      expect(shipment.reload.cost).to eq(20)
    end
  end

  describe '#cost=' do
    it 'parses well-formed decimal strings' do
      shipment = Spree::Fulfillment.new(cost: '7.42')

      expect(shipment.cost).to eq(BigDecimal('7.42'))
    end

    it 'raises on malformed strings instead of truncating them' do
      expect { Spree::Fulfillment.new(cost: '12 boxes') }.
        to raise_error(ArgumentError)
    end

    it 'casts blank strings to the zero default' do
      shipment = Spree::Fulfillment.new(cost: '')
      shipment.valid?

      expect(shipment.cost).to eq(0)
    end
  end

  describe '#tax_category' do
    let(:order) { spree_orders(:draft) }
    let(:fulfillment) { order.fulfillments.first }
    let(:reduced_rate_category) { Spree::TaxCategory.create!(name: 'Reduced') }
    let(:delivery_method) { spree_delivery_methods(:ups).tap { |method| method.update!(tax_category: reduced_rate_category) } }

    def select_rate(method)
      fulfillment.delivery_rates.destroy_all
      Spree::DeliveryRate.create!(cost: BigDecimal(10), fulfillment: fulfillment, delivery_method: method, selected: true)
      fulfillment.reload
    end

    it "is the classification the merchant set on the delivery method" do
      select_rate(delivery_method)

      expect(fulfillment.tax_category).to eq(reduced_rate_category)
      expect(fulfillment.tax_category_id).to eq(reduced_rate_category.id)
    end

    # The classification used to be read through the selected rate's tax_rate,
    # so a method classified for a rate the merchant never configured in the
    # destination reported no category — and delivery was then taxed under the
    # store's default one.
    it 'answers even when no tax rate covers that category' do
      select_rate(delivery_method)

      expect(Spree::TaxRate.for_tax_category(reduced_rate_category)).to be_empty
      expect(fulfillment.tax_category).to eq(reduced_rate_category)
    end

    it 'is nil when the delivery method carries no classification' do
      select_rate(spree_delivery_methods(:ups))

      expect(fulfillment.tax_category).to be_nil
      expect(fulfillment.tax_category_id).to be_nil
    end
  end

  describe '#selected_delivery_rate_id / #selected_delivery_rate_id=' do
    let(:order) { spree_orders(:draft) }
    let(:shipment) { order.fulfillments.first }
    let(:rate) do
      Spree::DeliveryRate.create!(
        fulfillment: spree_fulfillments(:empty_parcel),
        shipment: shipment,
        delivery_method: spree_delivery_methods(:fedex),
        cost: 20,
        selected: false
      )
    end

    it 'selects a rate by its prefixed ID and reads back the prefixed ID' do
      shipment.selected_delivery_rate_id = rate.prefixed_id

      expect(shipment.reload.selected_shipping_rate).to eq(rate)
      expect(shipment.selected_delivery_rate_id).to eq(rate.prefixed_id)
    end

    it 'selects a rate by its raw ID' do
      shipment.selected_delivery_rate_id = rate.id

      expect(shipment.reload.selected_shipping_rate).to eq(rate)
    end

    it "raises for a rate that doesn't belong to the shipment" do
      foreign_rate = spree_delivery_rates(:placed)

      expect { shipment.selected_delivery_rate_id = foreign_rate.prefixed_id }.
        to raise_error(ActiveRecord::RecordNotFound)
    end
  end

  context 'after_save' do
    context 'cost changes' do
      before do
        shipment.save!
        shipment.cost = shipment.cost + 10
      end

      it 'triggers the order recalculation' do
        expect(shipment.order).to receive(:recalculate_totals!)
        shipment.save
      end

      it 'does not trigger recalculation if shipment is fulfilled' do
        shipment.status = 'fulfilled'
        expect(shipment.order).not_to receive(:recalculate_totals!)
        shipment.save
      end
    end

    context 'cost does not change' do
      it 'does not trigger the order recalculation' do
        shipment.save!
        expect(shipment.order).not_to receive(:recalculate_totals!)
        shipment.save
      end
    end
  end

  # Legacy writer — removed in 6.3. Host code assigning tracking the old way
  # still lands it where every reader looks.
  describe '#tracking= (deprecated)' do
    before { allow(Spree::Deprecation).to receive(:warn) }

    it 'creates the primary delivery on save' do
      shipment.deliveries.destroy_all

      shipment.update!(tracking: '1Z879E930346834440')

      expect(Spree::Deprecation).to have_received(:warn).with(/tracking=/)
      expect(shipment.reload.tracking).to eq('1Z879E930346834440')
      expect(shipment.primary_delivery.carrier).to eq('ups')
    end

    it 'corrects the primary delivery when one exists' do
      shipment.update!(tracking: 'CORRECTED-1')

      expect(shipment.reload.deliveries.count).to eq(1)
      expect(shipment.tracking).to eq('CORRECTED-1')
    end
  end

  describe '#transfer_to_location' do
    # Order with 2 line items in order to be able to split one shipment into 2
    let(:order) { spree_orders(:placed_pair) }
    let!(:stock_location) do
      Spree::StockLocation.create!(
        name: 'Location 3',
        country_code: 'US',
        state_code: 'NY',
        active: true,
        propagate_all_variants: true,
        backorderable_default: true
      )
    end
    let(:variant) { order.line_items.first.variant }

    before do
      perform_enqueued_jobs(only: Spree::StockLocations::StockLevels::CreateJob)
      shipping_method = order.fulfillments.first.delivery_method
      shipping_method.calculator.preferences[:amount] = order.fulfillments.first.cost
      shipping_method.calculator.save!
    end

    it 'creates new shipment for same order' do
      shipment = order.fulfillments.first

      expect { shipment.transfer_to_location(variant, 1, stock_location).run! }.
        to change { order.reload.shipments.size }.from(1).to(2)
    end

    it 'sets the given stock location for new shipment' do
      shipment = order.fulfillments.first
      shipment.transfer_to_location(variant, 1, stock_location).run!

      new_shipment = order.reload.shipments.last

      expect(new_shipment.stock_location).not_to eq(shipment.stock_location)
    end

    it 'sets proper costs for new shipment' do
      shipment = order.fulfillments.first
      shipment.transfer_to_location(variant, 1, shipment.stock_location)

      new_shipment = order.reload.shipments.last
      # Cost must be the same since both come from the same stock location
      expect(new_shipment.cost).to eq(shipment.cost)
    end

    it 'updates `order.delivery_total` to the sum of shipments cost' do
      shipment = order.fulfillments.first
      shipment.transfer_to_location(variant, 1, shipment.stock_location)

      order.reload
      expect(order.delivery_total).to eq(order.shipments.sum(&:cost))
    end
  end

  context 'set up new inventory units' do
    let(:variant) { double('Variant', id: 9) }

    let(:params) do
      { variant_id: variant.id, status: 'on_hand', order_id: order.id, line_item_id: line_item.id, quantity: 1 }
    end

    before { allow(shipment).to receive_messages fulfillment_items: inventory_units }

    it 'associates variant and order' do
      expect(inventory_units).to receive(:create).with(params)
      shipment.set_up_inventory('on_hand', variant, order, line_item)
    end

    # A cart's id written into order_id dereferences as whatever ORDER shares
    # that id — during checkout the item silently linked itself to a stranger's
    # order, whose ship address then stood in for the customer's at rating,
    # and whose backorder queue could swallow the cart's units.
    it 'leaves order_id nil when the owner is a cart' do
      cart = spree_carts(:empty)

      expect(inventory_units).to receive(:create).with(params.merge(order_id: nil))
      shipment.set_up_inventory('on_hand', variant, cart, line_item)
    end
  end

  describe '.unfulfilled' do
    subject { described_class.unfulfilled }

    let!(:unfulfilled_shipments) { [spree_fulfillments(:draft), spree_fulfillments(:placed)] }
    let!(:fulfilled_shipments) do
      [spree_fulfillments(:empty_parcel), spree_fulfillments(:ready_to_ship)].each { |f| f.update_columns(status: 'fulfilled') }
    end

    it 'returns shipments nobody has handed over yet' do
      expect(subject).to include(*unfulfilled_shipments)
      expect(subject).not_to include(*fulfilled_shipments)
    end

    # ready_or_pending survives until 6.3 as an alias, since the two statuses
    # it named both became unfulfilled.
    it 'is what the deprecated ready_or_pending scope returns' do
      expect(described_class.ready_or_pending).to match_array(subject)
    end
  end

  describe 'events', events: true do
    let(:order) { spree_orders(:ready_to_ship) }
    let(:shipment) { order.fulfillments.first }

    describe 'shipped state transition' do
      before { shipment.update_column(:tracking, 'TRACK123') }

      # The fulfilled event carries notify_customer metadata so an admin can
      # suppress the shipment email for one dispatch.
      it 'publishes shipment.shipped event' do
        expect(shipment).to receive(:publish_event).
          with('shipment.shipped', nil, hash_including(notify_customer: true))
        allow(shipment).to receive(:publish_event).with(any_args)

        shipment.publish_fulfillment_fulfilled_event
      end
    end

    describe 'canceled state transition' do
      it 'publishes shipment.canceled event' do
        expect(shipment).to receive(:publish_event).with('shipment.canceled')
        allow(shipment).to receive(:publish_event).with(anything)

        shipment.publish_fulfillment_canceled_event
      end
    end
  end
  # The deprecated writer runs after commit, so it cannot write a second
  # record from inside this one's callback chain.
  describe 'the deprecated tracking writer under conflict' do
    before { allow(Spree::Deprecation).to receive(:warn) }

    it 'accepts a number another parcel already carries' do
      shipment.deliveries.destroy_all
      Spree::Delivery.create!(owner: shipment, tracking_number: 'TAKEN-1')
      second = spree_fulfillments(:draft).tap { |f| f.deliveries.destroy_all }
      Spree::Delivery.create!(owner: second, tracking_number: 'OTHER-1')

      expect { shipment.update!(tracking: 'OTHER-1') }.not_to raise_error
      expect(shipment.reload.tracking).to eq('OTHER-1')
    end
  end

  describe 'external references' do
    let(:other_store) { spree_stores(:other) }
    let(:record) { spree_orders(:ready_to_ship).tap { |order| order.update_columns(store_id: other_store.id) }.fulfillments.first }

    it_behaves_like 'files external references under its store'
  end
end
