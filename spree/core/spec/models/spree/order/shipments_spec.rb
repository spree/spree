require 'spec_helper'

describe Spree::Order, type: :model do
  use_record_fixtures

  let(:order) { spree_orders(:unpacked) }

  context 'ensure shipments will be updated' do
    before do
      Spree::Fulfillment.create!(order: order, stock_location: Spree::StockLocation.create!(
        name: 'Location 1',
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false
      ))
    end

    context "except when order is completed, that's OrderInventory job" do
      it "doesn't touch anything" do
        allow(order).to receive_messages completed?: true
        order.update_column(:delivery_total, 5)
        order.shipments.create!(stock_location: Spree::StockLocation.create!(
          name: 'Location 2',
          country_code: 'US',
          state_code: 'NY',
          active: true,
          backorderable_default: true,
          propagate_all_variants: false
        ))

        expect do
          order.ensure_updated_fulfillments
        end.not_to change(order, :delivery_total)

        expect do
          order.ensure_updated_fulfillments
        end.not_to change(order, :shipments)
      end
    end
  end
end
