require 'spec_helper'

describe Spree::Order do
  use_record_fixtures

  context 'when a discount zeroes the item total, but shipping raises the total above zero' do
    let!(:persisted_order) { spree_orders(:empty) }
    let!(:line_item) { spree_line_items(:unpacked) }
    let!(:shipping_method) do
      sm = Spree::DeliveryMethod.create!(
        name: 'UPS Ground 1',
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)
      )
      sm.calculator.preferred_amount = 10
      sm.save
      sm
    end

    before do
      persisted_order.line_items << line_item
      persisted_order.update!(ship_address: spree_addresses(:home))
      persisted_order.rebuild_fulfillments!
      persisted_order.set_fulfillments_cost
      Spree::Discount.create!(
        order: persisted_order,
        line_item: line_item,
        amount: -line_item.amount,
        label: 'Promotion',
        kind: 'manual'
      )
      persisted_order.recalculate_totals!
    end

    it 'still requires payment (shipping keeps the total above zero)' do
      expect(persisted_order.reload.payment_required?).to be(true)
    end
  end

  context 'when an order has a taxed shipment and applies a free shipping promotion' do
    let!(:order) { spree_orders(:empty) }
    let!(:line_item) { spree_line_items(:unpacked) }

    let!(:country) { Spree::Country.by_iso('FR') }
    let(:address) do
      spree_addresses(:home).tap do |address|
        address.update!(city: 'Paris', country_code: country.iso, state_code: nil, postal_code: '75001')
      end
    end

    let!(:tax_category) { Spree::TaxCategory.create!(name: 'Tax Category 1') }
    let!(:tax_rate) {
      Spree::TaxRate.create!(name: 'Tax Rate 1', amount: 0.2, tax_category: tax_category, country_code: country&.iso)
    }
    let!(:shipping_method) do
      sm = Spree::DeliveryMethod.create!(
        name: 'UPS Ground 2',
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
        tax_category: tax_category
      )
      sm.calculator.preferred_amount = 10
      sm.save
      sm
    end

    let!(:free_shipping_promotion) do
      Spree::Promotion.create!(name: 'Free shipping', code: 'freeship', kind: :coupon_code, starts_at: 1.hour.ago).
        tap { |promotion| Spree::Promotion::Actions::FreeShipping.create!(promotion: promotion) }
    end

    before do
      order.line_items << line_item
      order.ship_address = address
      order.rebuild_fulfillments!
      order.send :ensure_available_delivery_rates
      order.set_fulfillments_cost
      order.create_shipment_tax_charge!
    end

    it 'charges no fulfillment tax' do
      order.coupon_code = free_shipping_promotion.code
      Spree::PromotionHandler::Coupon.new(order).apply
      order.apply_free_shipping_promotions

      # Free shipping leaves nothing to tax. The row stays, at zero: since 6.0 a
      # matched rate always records its treatment, so reporting can tell a
      # zero-tax delivery from one nobody assessed.
      expect(order.tax_lines.for_fulfillments.sum(:amount)).to eq(0)
    end
  end
end
