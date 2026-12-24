require 'spec_helper'

RSpec.describe 'freight serialization' do
  use_record_fixtures

  let(:store) { @default_store }
  let(:carton) { Spree::PackageType.create!(store: store, name: 'Carton', kind: 'carton', length: 40, width: 30, height: 25, max_weight: 20) }
  let(:variant) do
    Spree::Variant.create!(
      product: spree_products(:shirt),
      sku: 'SKU-1',
      prices: [{ currency: 'USD', amount: 19.99 }],
      units_per_carton: 12,
      cartons_per_pallet: 40,
      carton_weight: 10,
      weight_unit: 'kg',
      carton_package_type: carton
    )
  end

  describe Spree::Api::V3::Admin::VariantSerializer do
    def render(record)
      described_class.new(record, params: { store: store, currency: store.default_currency }).to_h
    end

    it 'exposes the packing chain a merchant edits' do
      json = render(variant)

      expect(json['carton_package_type_id']).to eq(carton.prefixed_id)
      expect(json['cartons_per_pallet']).to eq(40)
      expect(json['carton_weight'].to_d).to eq(10)
      expect(json['units_per_pallet']).to eq(480)
    end

    it 'leaves the chain empty on a variant nobody packed' do
      json = render(spree_variants(:large_mug))

      expect(json['carton_package_type_id']).to be_nil
      expect(json['units_per_pallet']).to be_nil
    end
  end

  describe Spree::Api::V3::CartSerializer do
    let(:cart) { spree_carts(:empty) }

    def select_freight_rate(cart, **line)
      snapshot = Spree::FreightSummary.new(lines: [Spree::FreightSummary::Line.new(**line)]).as_json
      fulfillment = Spree::Fulfillment.create!(cart: cart, stock_location: spree_stock_locations(:warehouse))
      Spree::DeliveryRate.create!(
        delivery_method: Spree::DeliveryMethod.create!(name: 'UPS Ground 1',
                                                       calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)),
        fulfillment: fulfillment,
        selected: true,
        unpriced: true,
        cost: 0,
        metadata: { 'freight_summary' => snapshot }
      )
    end

    it 'reports the load the selected freight rate was quoted on' do
      Spree::LineItem.create!(price: 10, cart: cart, order: nil, variant: variant, quantity: 24)
      select_freight_rate(cart, variant_id: variant.prefixed_id, units: 24, cartons: 2, pallets: 1, complete: true)

      summary = described_class.new(cart.reload, params: { store: store }).to_h['freight_summary']

      expect(summary['total_cartons']).to eq(2)
      expect(summary['total_pallets']).to eq(1)
      expect(summary['complete']).to be(true)
    end

    # A buyer is told how big their shipment is, not which SKU accounts for
    # which part of it — that breakdown is the warehouse's, and lives on the
    # admin shape.
    it 'sends totals without the per-product breakdown' do
      Spree::LineItem.create!(price: 10, cart: cart, order: nil, variant: variant, quantity: 24)
      select_freight_rate(cart, variant_id: variant.prefixed_id, sku: 'SECRET-SKU', units: 24, cartons: 2, complete: true)

      summary = described_class.new(cart.reload, params: { store: store }).to_h['freight_summary']

      expect(summary['total_cartons']).to eq(2)
      expect(summary).not_to have_key('lines')
    end

    # Measured goods are not a freight shipment until a freight rate says so:
    # a retail basket reports nothing, however it is packed.
    it 'reports nothing before a freight rate is selected' do
      Spree::LineItem.create!(price: 10, cart: cart, order: nil, variant: variant, quantity: 24)

      expect(described_class.new(cart.reload, params: { store: store }).to_h['freight_summary']).to be_nil
    end
  end

  describe Spree::Api::V3::FulfillmentSerializer do
    # The rate says quoted-after-review; the fulfillment's own shipping line
    # must not undercut it with $0.00.
    it 'carries the unpriced flag and label through the fulfillment' do
      fulfillment = spree_fulfillments(:empty_parcel)
      Spree::DeliveryRate.create!(
        delivery_method: Spree::DeliveryMethod.create!(name: 'UPS Ground 2',
                                                       calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)),
        fulfillment: fulfillment,
        cost: 0,
        unpriced: true,
        selected: true
      )
      fulfillment.reload.update_amounts

      json = described_class.new(fulfillment.reload, params: { store: store }).to_h

      expect(json['unpriced']).to be(true)
      expect(json['display_cost']).to eq(I18n.t('spree.delivery_rates.quoted_after_review'))
    end

    # display_cost and display_total sit side by side in the same payload;
    # one saying "quoted after review" while the other says $0.00 is the
    # free-shipping lie in a different field.
    it 'says the same on every money display, and is not free' do
      fulfillment = spree_fulfillments(:empty_parcel)
      Spree::DeliveryRate.create!(
        delivery_method: Spree::DeliveryMethod.create!(name: 'UPS Ground 3',
                                                       calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)),
        fulfillment: fulfillment,
        cost: 0,
        unpriced: true,
        selected: true
      )
      fulfillment.reload.update_amounts

      json = described_class.new(fulfillment.reload, params: { store: store }).to_h

      expect(json['display_total']).to eq(I18n.t('spree.delivery_rates.quoted_after_review'))
      expect(fulfillment.reload).not_to be_free
    end

    it 'stays money for a priced fulfillment' do
      fulfillment = spree_fulfillments(:empty_parcel)
      Spree::DeliveryRate.create!(
        delivery_method: Spree::DeliveryMethod.create!(name: 'UPS Ground 4',
                                                       calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)),
        fulfillment: fulfillment,
        cost: 12,
        selected: true
      )
      fulfillment.reload.update_amounts

      json = described_class.new(fulfillment.reload, params: { store: store }).to_h

      expect(json['unpriced']).to be(false)
      expect(json['display_cost'].to_s).to eq('$12.00')
    end
  end

  describe Spree::Api::V3::DeliveryRateSerializer do
    let(:fulfillment) { spree_fulfillments(:empty_parcel) }

    it 'says a freight rate is unpriced rather than free' do
      rate = Spree::DeliveryRate.create!(
        delivery_method: Spree::DeliveryMethod.create!(name: 'UPS Ground 5',
                                                       calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)),
        fulfillment: fulfillment,
        cost: 0,
        unpriced: true
      )

      json = described_class.new(rate, params: { store: store }).to_h

      expect(json['unpriced']).to be(true)
      expect(json['display_cost']).to eq(I18n.t('spree.delivery_rates.quoted_after_review'))
    end

    # A storefront rendering the total rather than the cost would otherwise
    # show "$0.00" over a container of goods nobody has quoted yet.
    it 'says the same on every money display, not just the cost' do
      rate = Spree::DeliveryRate.create!(
        delivery_method: Spree::DeliveryMethod.create!(name: 'UPS Ground 6',
                                                       calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)),
        fulfillment: fulfillment,
        cost: 0,
        unpriced: true
      )

      json = described_class.new(rate, params: { store: store }).to_h

      expect(json['display_total']).to eq(I18n.t('spree.delivery_rates.quoted_after_review'))
    end

    it 'carries the frozen summary the provider quoted against' do
      snapshot = Spree::FreightSummary.new(
        lines: [Spree::FreightSummary::Line.new(units: 48, cartons: 4, pallets: 1,
                                                volume: BigDecimal('0.12'), weight: BigDecimal('40'),
                                                complete: true)]
      ).as_json
      rate = Spree::DeliveryRate.create!(
        delivery_method: Spree::DeliveryMethod.create!(name: 'UPS Ground 7',
                                                       calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)),
        fulfillment: fulfillment,
        cost: 0,
        unpriced: true,
        metadata: { 'freight_summary' => snapshot }
      )

      summary = described_class.new(rate, params: { store: store }).to_h['freight_summary']

      expect(summary['total_cartons']).to eq(4)
      expect(summary['total_volume'].to_d).to eq(BigDecimal('0.12'))
    end

    it 'sends totals without the per-product breakdown' do
      snapshot = Spree::FreightSummary.new(
        lines: [Spree::FreightSummary::Line.new(variant_id: 'variant_abc', sku: 'SECRET-SKU',
                                                units: 48, cartons: 4, complete: true)]
      ).as_json
      rate = Spree::DeliveryRate.create!(
        delivery_method: Spree::DeliveryMethod.create!(name: 'UPS Ground 8',
                                                       calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)),
        fulfillment: fulfillment,
        cost: 0,
        unpriced: true,
        metadata: { 'freight_summary' => snapshot }
      )

      summary = described_class.new(rate, params: { store: store }).to_h['freight_summary']

      expect(summary['total_cartons']).to eq(4)
      expect(summary).not_to have_key('lines')
    end

    it 'leaves an ordinary parcel rate priced and unsummarized' do
      rate = Spree::DeliveryRate.create!(
        delivery_method: Spree::DeliveryMethod.create!(name: 'UPS Ground 9',
                                                       calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)),
        fulfillment: fulfillment,
        cost: 12
      )

      json = described_class.new(rate, params: { store: store }).to_h

      expect(json['unpriced']).to be(false)
      expect(json['freight_summary']).to be_nil
    end
  end
end
