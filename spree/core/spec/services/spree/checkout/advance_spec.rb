require 'spec_helper'

module Spree
  describe Checkout::Advance do
    use_record_fixtures

    subject { described_class.call(order: cart) }

    let(:store) { @default_store }
    let(:cart) { spree_carts(:ready_for_delivery) }

    it 'recalculates the cart and returns success' do
      expect(subject).to be_success
      expect(subject.value).to eq(cart)
    end

    it 'proposes fulfillments when an address is present and none exist' do
      cart.fulfillments.destroy_all
      cart.reload

      expect(subject).to be_success
      expect(cart.reload.fulfillments).to be_present
    end

    it 'proposes fulfillments for a pure-pickup cart with no shipping address' do
      pickup_location = Spree::StockLocation.create!(
        name: 'Location 1',
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        pickup_enabled: true,
        pickup_stock_policy: 'any',
        store: store
      )
      Spree::DeliveryMethod.create!(
        name: 'Store pickup 1',
        fulfillment_provider: 'Spree::FulfillmentProvider::Pickup',
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 0),
        store: store
      )

      cart.fulfillments.destroy_all
      cart.update!(ship_address: nil, preferred_stock_location_id: pickup_location.id)
      cart.reload

      expect(subject).to be_success
      expect(cart.reload.fulfillments).to be_present
    end

    context 'with shipping method selection' do
      let!(:other_method) do
        Spree::DeliveryMethod.create!(
          name: 'UPS Ground 1',
          calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)
        ).tap do |delivery_method|
          delivery_method.calculator.preferred_amount = 33
          delivery_method.calculator.save!
        end
      end

      it 'selects the requested delivery method during advancement' do
        cart.rebuild_fulfillments!
        result = described_class.call(order: cart, shipping_method_id: other_method.id)

        expect(result).to be_success
        expect(cart.reload.fulfillments.first.delivery_method&.id).to eq(other_method.id)
      end
    end

    it 'keeps completion out of scope — advancing never completes the cart' do
      expect(subject).to be_success
      expect(cart.reload.completed_at).to be_nil
    end
  end
end
