require 'spec_helper'

RSpec.shared_examples 'a purchase lifecycle host' do
  describe '#in_checkout?' do
    it 'begins once checkout-only data appears and ends at completion' do
      expect(new_record).not_to be_in_checkout
      expect(new_record(email: 'buyer@example.com')).to be_in_checkout
      expect(new_record(ship_address: spree_addresses(:home))).to be_in_checkout
      expect(new_record(email: 'buyer@example.com', completed_at: Time.current)).not_to be_in_checkout
    end
  end

  describe '#can_be_deleted?' do
    it 'is true only for an open record without settled payments' do
      expect(new_record).to be_can_be_deleted
      expect(new_record(completed_at: Time.current)).not_to be_can_be_deleted

      record = new_record_with_line_items
      create_payment(record, status: 'completed', amount: record.total)
      expect(record.reload).not_to be_can_be_deleted
    end
  end

  describe '#backordered?' do
    it 'reflects backordered items on fulfillments that are still going out' do
      record = new_record_with_line_items
      live = create_fulfillment(record)
      canceled = create_fulfillment(record, status: 'canceled')
      item = Spree::FulfillmentItem.create!(
        variant: spree_variants(:shirt),
        order: spree_orders(:empty),
        quantity: 1,
        fulfillment: canceled,
        line_item: record.line_items.first,
        status: 'backordered'
      )

      expect(record).not_to be_backordered

      item.update_columns(fulfillment_id: live.id)
      expect(record).to be_backordered
    end
  end

  describe '#guest_checkout_disallowed?' do
    it 'never blocks a signed-in customer' do
      expect(new_record(customer: spree_customers(:jane)).guest_checkout_disallowed?).to be(false)
    end

    it 'follows the channel guest-checkout setting for guests' do
      record = new_record
      record.valid? # resolve the default channel

      record.channel.preferred_guest_checkout = false
      expect(record.guest_checkout_disallowed?).to be(true)

      record.channel.preferred_guest_checkout = true
      expect(record.guest_checkout_disallowed?).to be(false)
    end

    it 'blocks guests on a prices_hidden channel even when guest checkout is on' do
      record = new_record
      record.valid? # resolve the default channel

      record.channel.preferred_guest_checkout = true
      record.channel.preferred_storefront_access = 'prices_hidden'

      expect(record.guest_checkout_disallowed?).to be(true)
    end

    it 'blocks guests on an approval_required channel even when guest checkout is on' do
      record = new_record
      record.valid? # resolve the default channel

      record.channel.preferred_guest_checkout = true
      record.channel.preferred_storefront_access = 'approval_required'

      expect(record.guest_checkout_disallowed?).to be(true)
    end
  end
end

RSpec.describe Spree::Purchase::Lifecycle do
  use_record_fixtures

  def create_payment(record, **attributes)
    Spree::Payment.create!(
      "#{record.model_name.element}": record,
      payment_method: spree_payment_methods(:credit_card),
      source: spree_credit_cards(:ready_to_ship),
      **attributes
    )
  end

  let(:store) { @default_store }

  def create_fulfillment(record, **attributes)
    Spree::Fulfillment.create!(
      "#{record.model_name.element}": record,
      stock_location: spree_stock_locations(:warehouse),
      **attributes
    )
  end

  context 'included in Spree::Cart' do
    def new_record(customer: nil, **attributes)
      Spree::Cart.new(store: @default_store, currency: 'USD', customer: customer, **attributes)
    end

    def new_record_with_line_items
      spree_carts(:filled)
    end

    it_behaves_like 'a purchase lifecycle host'
  end

  context 'included in Spree::Order' do
    def new_record(customer: nil, **attributes)
      Spree::Order.new(store: @default_store, currency: 'USD', customer: customer, **attributes)
    end

    def new_record_with_line_items
      spree_orders(:draft)
    end

    it_behaves_like 'a purchase lifecycle host'
  end
end
