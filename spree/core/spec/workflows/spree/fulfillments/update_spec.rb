require 'spec_helper'

RSpec.describe Spree::Fulfillments::Update do
  use_record_fixtures

  let(:store) { @default_store }
  let!(:delivery_method) do
    Spree::DeliveryMethod.create!(
      name: 'UPS Ground 1',
      calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
      store: store
    )
  end
  let(:order) { spree_orders(:draft) }
  let(:fulfillment) { order.fulfillments.first }

  describe 'moving the fulfillment to another origin' do
    let(:other_location) do
      Spree::StockLocation.create!(
        country_code: 'US',
        state_code: 'NY',
        active: true,
        store: store,
        name: "Warehouse #{SecureRandom.hex(3)}",
        propagate_all_variants: true,
        backorderable_default: true
      )
    end

    # Rates are quoted per origin, so leaving the old ones in place would offer
    # the customer a method the new warehouse may not even serve.
    it 're-quotes the delivery rates against the new location' do
      original_rate_ids = fulfillment.delivery_rates.map(&:id)

      result = described_class.call(
        fulfillment: fulfillment,
        fulfillment_attributes: { stock_location_id: other_location.id }
      )

      expect(result).to be_success
      expect(fulfillment.reload.stock_location_id).to eq(other_location.id)
      expect(fulfillment.delivery_rates.map(&:id)).not_to match_array(original_rate_ids)
      expect(fulfillment.selected_delivery_rate).to be_present
    end

    # Invoices read the location as where the goods shipped from.
    it 'refuses once the goods have shipped, while tracking is still corrected' do
      original_location_id = fulfillment.stock_location_id
      fulfillment.update_columns(status: 'fulfilled', fulfilled_at: Time.current)

      result = described_class.call(fulfillment: fulfillment, fulfillment_attributes: { stock_location_id: other_location.id })

      expect(result).to be_failure
      expect(fulfillment.errors.full_messages.join).to include('cannot change once the goods have shipped')
      expect(fulfillment.reload.stock_location_id).to eq(original_location_id)
      expect(described_class.call(fulfillment: fulfillment, fulfillment_attributes: { tracking: 'XYZ789' })).to be_success
    end

    it 'refuses when the goods shipped after the fulfillment was loaded' do
      Spree::Fulfillment.where(id: fulfillment.id).update_all(status: 'fulfilled', fulfilled_at: Time.current)

      result = described_class.call(fulfillment: fulfillment, fulfillment_attributes: { stock_location_id: other_location.id })

      expect(result).to be_failure
      expect(fulfillment.reload.stock_location_id).not_to eq(other_location.id)
    end

    it 'leaves the rates alone when the location is merely resubmitted' do
      original_rate_ids = fulfillment.delivery_rates.map(&:id).sort

      described_class.call(
        fulfillment: fulfillment,
        fulfillment_attributes: { stock_location_id: fulfillment.stock_location_id }
      )

      expect(fulfillment.reload.delivery_rates.map(&:id).sort).to eq(original_rate_ids)
    end
  end

  describe 'hooks' do
    before { Spree.hooks.clear! }
    after { Spree.hooks.clear! }

    it 'lets a validate handler veto the move before anything is written' do
      original_location_id = fulfillment.stock_location_id
      other_location = Spree::StockLocation.create!(
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        store: store,
        name: "Blocked #{SecureRandom.hex(3)}"
      )

      Spree.hooks.register('fulfillments.update.validate') do |flow|
        flow.reject!('this warehouse is at capacity') if flow.origin_changed?
      end

      result = described_class.call(
        fulfillment: fulfillment,
        fulfillment_attributes: { stock_location_id: other_location.id }
      )

      expect(result).to be_failure
      expect(fulfillment.reload.stock_location_id).to eq(original_location_id)
    end

    it 'notifies after_update handlers once the change is committed' do
      observed = nil
      Spree.hooks.register('fulfillments.update.after_update') { |flow| observed = flow.fulfillment.tracking }

      described_class.call(fulfillment: fulfillment, fulfillment_attributes: { tracking: 'XYZ789' })

      expect(observed).to eq('XYZ789')
    end
  end

  describe 'the deprecated shipment keywords' do
    it 'still updates through the old names, with a warning' do
      expect(Spree::Deprecation).to receive(:warn).at_least(:once)

      result = described_class.call(
        shipment: fulfillment,
        shipment_attributes: { tracking: 'ABC123' }
      )

      expect(result).to be_success
      expect(fulfillment.reload.tracking).to eq('ABC123')
    end
  end

  describe 'tracking' do
    it 'creates the primary delivery from the tracking shortcut' do
      fulfillment.deliveries.destroy_all

      result = described_class.call(
        fulfillment: fulfillment,
        fulfillment_attributes: { tracking: '421432', tracking_carrier: 'inpost' }
      )

      expect(result).to be_success
      expect(fulfillment.reload.tracking).to eq('421432')
      expect(fulfillment.primary_delivery.carrier).to eq('inpost')
    end

    # A corrected number is a different parcel as far as the carrier is
    # concerned, so its journey starts over.
    it 'corrects the primary delivery and resets its carrier status' do
      fulfillment.primary_delivery.update_columns(status: 'in_transit')

      described_class.call(fulfillment: fulfillment, fulfillment_attributes: { tracking: 'NEW-1' })

      expect(fulfillment.reload.deliveries.count).to eq(1)
      expect(fulfillment.primary_delivery.tracking_number).to eq('NEW-1')
      expect(fulfillment.primary_delivery.status).to eq('pending')
    end
  end
end
