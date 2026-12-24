require 'spec_helper'

RSpec.describe Spree::OrderGroup, type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:group) do
    Spree::OrderGroup.create!(
      customer: spree_customers(:jane),
      currency: 'USD',
      email: 'buyer@example.com',
      store: store
    )
  end
  let(:seller) { spree_sellers(:northwind) }

  # A split checkout as it leaves completion: each child holds a seller's item
  # and the parcel that ships it, from a location and by a method of its own.
  # With a shared stock location every child ships out of one warehouse on one
  # method, which is what a divided parcel looks like after the split clones it.
  def group_with_parcels(sellers_count, shared_stock_location: false)
    group = Spree::OrderGroup.create!(customer: spree_customers(:kim), currency: 'USD', email: 'kim@example.com', store: store)
    orders = [spree_orders(:placed), spree_orders(:other_placed), spree_orders(:third_placed)].first(sellers_count)

    orders.each_with_index do |order, index|
      seller = Spree::Seller.create!(name: "Seller #{index + 1}", status: 'approved', store: store)
      order.update!(order_group: group, seller: seller, customer: group.customer)
      order.line_items.update_all(seller_id: seller.id)
      next if shared_stock_location || index.zero?

      fulfillment = order.fulfillments.first
      location = Spree::StockLocation.create!(name: "#{seller.name} warehouse", country_code: 'US', state_code: 'NY')
      fulfillment.update_columns(stock_location_id: location.id)
      fulfillment.delivery_rates.update_all(delivery_method_id: spree_delivery_methods([:ups, :fedex, :dhl][index]).id)
    end

    group.reload
  end

  def store_credit_payment(group, **attributes)
    Spree::Payment.create!(
      order_group: group,
      payment_method: Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit', auto_capture: true, store: store),
      **attributes
    )
  end

  let(:new_record) { Spree::OrderGroup.new(email: 'buyer@example.com', currency: 'USD') }

  it_behaves_like 'metadata'

  describe 'derived money' do
    before do
      spree_orders(:empty).update!(order_group: group, total: 30, item_total: 25)
      spree_orders(:other_empty).update!(order_group: group, seller: seller, total: 20, item_total: 18)
    end

    it 'totals what the children came to' do
      expect(group.reload.total).to eq(50)
      expect(group.item_total).to eq(43)
    end
  end

  describe '#tax_total' do
    # Each child's own tax, summed — and so equal to the two halves the group
    # rolls up separately, which is what a summary adds beside them.
    it 'is what the children were taxed, in the one figure a summary shows' do
      spree_orders(:empty).update!(order_group: group, included_tax_total: 2, additional_tax_total: 3)
      spree_orders(:other_empty).update!(order_group: group, seller: seller, included_tax_total: 1, additional_tax_total: 4)

      group.reload

      expect(group.tax_total).to eq(10)
      expect(group.tax_total).to eq(group.included_tax_total + group.additional_tax_total)
    end

    it 'is zero when nothing was taxed' do
      expect(Spree::OrderGroup.create!(
        customer: spree_customers(:sam),
        currency: 'USD',
        email: 'buyer@example.com',
        store: store
      ).tax_total).to eq(0)
    end
  end

  describe '#amount_due' do
    let(:group) { group_with_parcels(2) }
    let(:total) { group.reload.total }

    # Read through a fresh instance: a group memoizes its derived money, and
    # validating a payment against one computes that before the payment it is
    # about to hold exists.
    def settled = described_class.find(group.id)

    it 'is the whole purchase while nothing has been collected' do
      expect(settled.amount_due).to eq(total)
    end

    it 'counts only refunds the provider completed' do
      payment = Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-1',
        order: nil,
        order_group: group,
        amount: total,
        status: 'completed'
      )
      child = group.orders.first
      Spree::PaymentSplit.create!(
        currency: 'USD',
        refunded_amount: 0,
        payment: payment,
        order: child,
        authorized_amount: child.total,
        captured_amount: child.total
      )
      Spree::Refund.create!(
        transaction_id: 'refund-1',
        reason: Spree::RefundReason.create!(name: 'Goodwill 1'),
        status: 'requested',
        payment: payment,
        order: child,
        amount: 5
      )
      Spree::Refund.create!(
        transaction_id: 'refund-2',
        reason: Spree::RefundReason.create!(name: 'Goodwill 2'),
        status: 'failed',
        failure_reason: 'Refused by the provider',
        payment: payment,
        order: child,
        amount: 5
      )

      expect(settled.payment_total).to eq(total)
      expect(settled.amount_due).to eq(0)
    end

    it 'is nothing once the payment the group holds covers it' do
      Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-2',
        order: nil,
        order_group: group,
        amount: total,
        status: 'completed'
      )

      expect(settled.amount_due).to eq(0)
    end

    # Store credit is applied against the group, so only the group can take it
    # off — a child reads no payments at all and would report the full amount.
    # The credit is captured, so the 30 is already counted as paid; the card
    # still owes the rest.
    it 'counts captured store credit once while the rest is still owed' do
      store_credit = Spree::StoreCredit.create!(
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        store: store,
        customer: group.customer,
        amount: 30
      )
      store_credit_payment(group, source: store_credit, amount: 30, status: 'completed')
      Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-3',
        order: nil,
        order_group: group,
        amount: total - 30,
        status: 'pending'
      )

      expect(settled.amount_due).to eq(total - 30)
    end

    it 'takes applied store credit off, and never goes negative' do
      store_credit = Spree::StoreCredit.create!(
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        store: store,
        customer: group.customer,
        amount: total
      )
      store_credit_payment(group, source: store_credit, amount: total, status: 'completed')

      expect(settled.amount_due).to eq(0)
    end
  end

  describe '#fulfillment_status' do
    it 'is nil while no child has one' do
      spree_orders(:empty).tap { |order| order.update!(order_group: group) }

      expect(group.reload.fulfillment_status).to be_nil
    end

    it 'reports the shared status when the children agree' do
      spree_orders(:empty, :other_empty).each { |order| order.update!(order_group: group, fulfillment_status: 'unfulfilled') }

      expect(group.reload.fulfillment_status).to eq('unfulfilled')
    end

    it 'reports partial when they disagree' do
      spree_orders(:empty).update!(order_group: group, fulfillment_status: 'fulfilled')
      spree_orders(:other_empty).update!(order_group: group, fulfillment_status: 'unfulfilled')

      expect(group.reload.fulfillment_status).to eq('partial')
    end

    # A recalled parcel does not describe the whole purchase.
    it 'ignores a canceled child while another is live' do
      spree_orders(:empty).update!(order_group: group, fulfillment_status: 'canceled')
      spree_orders(:other_empty).update!(order_group: group, fulfillment_status: 'fulfilled')

      expect(group.reload.fulfillment_status).to eq('fulfilled')
    end

    it 'is canceled only when every child is' do
      spree_orders(:empty, :other_empty).each { |order| order.update!(order_group: group, fulfillment_status: 'canceled') }

      expect(group.reload.fulfillment_status).to eq('canceled')
    end
  end

  describe '#fulfillment_groups' do
    # The whole point: "how many orders" and "how many parcels" are different
    # numbers, and a customer is owed the second.
    it 'counts one parcel per warehouse-and-method, not one per child order' do
      group = group_with_parcels(3)

      expect(group.orders.count).to eq(3)
      expect(group.fulfillment_groups.size).to eq(3)
    end

    it 'collapses the halves of a parcel the split divided' do
      group = group_with_parcels(3, shared_stock_location: true)

      expect(group.orders.count).to eq(3)
      expect(group.fulfillment_groups.size).to eq(1)
    end

    it 'gives a divided parcel back the whole charge the customer was quoted' do
      group = group_with_parcels(2, shared_stock_location: true)
      quoted = group.fulfillments.sum(&:discounted_cost)

      expect(group.fulfillment_groups.sole.cost).to eq(quoted)
    end

    it 'carries the goods and the sellers of every half it collapsed' do
      group = group_with_parcels(2, shared_stock_location: true)
      parcel = group.fulfillment_groups.sole

      expect(parcel.line_items).to match_array(group.line_items)
      expect(parcel.sellers).to match_array(group.sellers)
    end

    # Fulfillment#delivery_method falls back to an unselected rate, and the
    # split's clone copies only the selected one — so the fallback would leave
    # two halves of one box looking like two parcels.
    it 'collapses halves whose rate was never selected' do
      group = group_with_parcels(2, shared_stock_location: true)
      first, second = group.fulfillments.order(:id).to_a
      first.delivery_rates.update_all(selected: false)
      second.delivery_rates.destroy_all

      expect(group.reload.fulfillment_groups.size).to eq(1)
    end

    it 'names each parcel by the rate the customer chose' do
      group = group_with_parcels(2)

      expect(group.fulfillment_groups.map(&:name)).to all(be_present)
    end

    describe 'the pickup location of a parcel' do
      let(:group) { group_with_parcels(2, shared_stock_location: true) }
      let(:counter) { group.fulfillments.first.stock_location }

      before do
        counter.update!(pickup_enabled: true)
        pickup = Spree::DeliveryMethod.create!(
          name: 'Store pickup 1',
          fulfillment_provider: 'Spree::FulfillmentProvider::Pickup',
          calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 0)
        )
        group.fulfillments.each do |fulfillment|
          fulfillment.delivery_rates.destroy_all
          fulfillment.add_delivery_method(pickup, true)
        end
      end

      it 'is the counter while any half of the parcel is still to be collected' do
        group.fulfillments.order(:id).first.update_columns(status: 'canceled')

        expect(group.reload.fulfillment_groups.sole.pickup_location).to eq(counter)
      end

      it 'is nil once every half of the parcel is canceled' do
        group.fulfillments.update_all(status: 'canceled')

        expect(group.reload.fulfillment_groups.sole.pickup_location).to be_nil
      end
    end
  end

  describe 'a line packed from two warehouses' do
    let(:group) { group_with_parcels(1) }
    let(:order) { group.orders.sole }
    let(:line_item) { order.line_items.sole }

    before do
      line_item.update_columns(quantity: 3)
      order.fulfillments.sole.fulfillment_items.sole.update_columns(quantity: 2)
      second_parcel = order.fulfillments.create!(cost: 100, stock_location: Spree::StockLocation.create!(
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        name: 'Overflow'
      ))
      second_parcel.add_delivery_method(spree_delivery_methods(:ups), true)
      second_parcel.fulfillment_items.create!(
        order_id: order.id, variant_id: line_item.variant_id, line_item_id: line_item.id, quantity: 1
      )
      group.reload
    end

    it 'ships in two parcels' do
      expect(group.fulfillment_groups.size).to eq(2)
    end

    # Both parcels carry the same line, so printing the line's own quantity in
    # each would show the customer more goods than they bought.
    it 'tells each parcel only what it carries' do
      expect(group.fulfillment_groups.map { |parcel| parcel.manifest.sum(&:quantity) }).to contain_exactly(2, 1)
    end

    # An exchange ships its replacement against the original line item.
    it 'keeps a replacement apart from the line it rides on, summing each variant across fulfillments' do
      replacement = Spree::Variant.create!(sku: 'SKU-1', prices: [{ currency: 'USD', amount: 19.99 }], product: line_item.product)
      fulfillments = order.fulfillments.order(:id).to_a
      fulfillments.last.fulfillment_items.create!(
        order_id: order.id, variant_id: replacement.id, line_item_id: line_item.id, quantity: 1, replacement: true
      )
      parcel = Spree::FulfillmentGroup.new(fulfillments: fulfillments.each(&:reload))

      expect(parcel.manifest.map { |item| [item.variant, item.quantity] }).
        to contain_exactly([line_item.variant, 3], [replacement, 1])
    end

    it 'still counts the line once as fulfilled' do
      expect(group.unfulfilled_line_items).to be_empty
    end
  end

  describe '#gift_card_total' do
    # The group claims every payment at completion, so a child asked for its
    # own gift-card total answers zero — and a confirmation rolling those up
    # would omit a deduction its own total line makes.
    it 'reads the payments the group holds, not the children it took them from' do
      group = group_with_parcels(2)
      gift_card = Spree::GiftCard.create!(store: store, amount: 25)
      store_credit = Spree::StoreCredit.create!(
        customer: spree_customers(:sam),
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        amount: 25,
        originator: gift_card,
        store: store
      )
      group.orders.first.update!(gift_card: gift_card)
      store_credit_payment(group, source: store_credit, amount: 25)

      expect(group.reload.gift_card_total).to eq(25)
    end

    it 'is zero without a gift card' do
      expect(Spree::OrderGroup.create!(
        customer: spree_customers(:sam),
        currency: 'USD',
        email: 'buyer@example.com',
        store: store
      ).gift_card_total).to eq(0)
    end
  end

  describe '#unfulfilled_line_items' do
    it 'is empty when every item travels in a parcel' do
      group = group_with_parcels(2)

      expect(group.unfulfilled_line_items).to be_empty
    end

    # A download has nothing to ship, and a confirmation organised by parcel
    # would otherwise never mention it.
    it 'names what no parcel carries' do
      group = group_with_parcels(2)
      digital_order = spree_orders(:empty).tap { |order| order.update!(order_group: group) }
      download = Spree::LineItem.create!(quantity: 1, price: 10, order: digital_order, variant: spree_variants(:shirt))

      expect(group.reload.unfulfilled_line_items).to match_array([download])
    end
  end

  describe 'facts about the purchase rather than one seller\'s part of it' do
    it 'answers for the locale, the PO number and who to address' do
      group = group_with_parcels(2)
      group.orders.each { |order| order.update_columns(locale: 'de', po_number: 'PO-4471') }

      expect(group.reload.locale).to eq('de')
      expect(group.po_number).to eq('PO-4471')
      expect(group.name).to eq(group.bill_address&.full_name || group.ship_address&.full_name)
    end

    it "answers for the shopper's custom fields from every child, the first child's value first, never an admin-only one" do
      group = Spree::OrderGroup.create!(customer: spree_customers(:kim), currency: 'USD', email: 'kim@example.com', store: store)
      spree_orders(:empty, :other_empty).each { |order| order.update!(order_group: group) }
      first_order, second_order = group.orders.order(:id).to_a
      note = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::Order',
        label: 'Order Notes',
        store: store,
        key: 'note'
      )
      slot = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::Order',
        label: 'Order Notes',
        store: store,
        key: 'slot'
      )
      risk = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        field_type: 'Spree::CustomFields::ShortText',
        resource_type: 'Spree::Order',
        label: 'Order Notes',
        storefront_visible: false,
        store: store,
        key: 'risk'
      )
      first_order.set_custom_field(note, 'Ring twice')
      second_order.set_custom_field(note, 'Edited later')
      second_order.set_custom_field(slot, 'Morning')
      first_order.set_custom_field(risk, 'High')

      expect(group.storefront_custom_fields.map(&:value)).to eq(['Ring twice', 'Morning'])
      expect(Spree::OrderGroup.create!(
        customer: spree_customers(:sam),
        currency: 'USD',
        email: 'buyer@example.com',
        store: store
      ).storefront_custom_fields).to eq([])
    end
  end

  describe '#sellers' do
    it 'names the sellers it reached, first-party contributing none' do
      spree_orders(:empty).tap { |order| order.update!(order_group: group) }
      spree_orders(:other_empty).tap { |order| order.update!(order_group: group, seller: seller) }

      expect(group.reload.sellers).to contain_exactly(seller)
      expect(group).to be_includes_first_party
    end
  end

  describe 'children' do
    it 'refuses to be destroyed while it holds orders' do
      spree_orders(:empty).tap { |order| order.update!(order_group: group) }

      expect(group.reload.destroy).to be false
      expect(group.errors[:base]).to be_present
    end
  end
end
