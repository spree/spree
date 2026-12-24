require 'spec_helper'

RSpec.describe Spree::FreightSummary do
  use_record_fixtures

  let(:store) { @default_store }
  let(:carton) { Spree::PackageType.create!(kind: 'carton', name: 'Carton', length: 40, width: 30, height: 25, dimensions_unit: 'cm') }

  let(:tared_carton) do
    Spree::PackageType.create!(
      kind: 'carton', name: 'Tared carton', length: 40, width: 30, height: 25, dimensions_unit: 'cm', weight: 0.4, weight_unit: 'kg'
    )
  end

  # 40 x 30 x 25 cm = 0.03 CBM per carton.
  let(:packed_variant) do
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

  def summary_for(pairs)
    contents = pairs.map do |variant, quantity|
      Spree::Stock::ContentItem.new(Spree::FulfillmentItem.new(
                                      order: spree_orders(:empty),
                                      line_item: spree_line_items(:unpacked),
                                      fulfillment: spree_fulfillments(:empty_parcel),
                                      status: 'on_hand',
                                      variant: variant,
                                      quantity: quantity
                                    ))
    end

    described_class.build(contents)
  end

  describe 'a fully packed cart' do
    subject(:summary) { summary_for([[packed_variant, 24]]) }

    it 'counts units, cartons and pallets along the packing chain' do
      expect(summary.total_units).to eq(24)
      expect(summary.total_cartons).to eq(2)
      expect(summary.total_pallets).to eq(1)
    end

    it 'measures volume from the carton, not the loose goods' do
      expect(summary.total_volume).to eq(BigDecimal('0.06'))
    end

    it 'weighs the packed cartons' do
      expect(summary.total_weight).to eq(BigDecimal('20'))
    end

    it 'reports itself complete' do
      expect(summary).to be_complete
    end
  end

  it 'rounds a part carton up, because a part carton still ships as one' do
    expect(summary_for([[packed_variant, 13]]).total_cartons).to eq(2)
  end

  describe 'a variant with no carton' do
    let(:loose_variant) do
      spree_variants(:large_mug).tap do |variant|
        variant.update!(width: 10, height: 10, depth: 10, dimensions_unit: 'cm', weight: 2, weight_unit: 'kg')
      end
    end

    subject(:summary) { summary_for([[loose_variant, 3]]) }

    it 'falls back to the goods own measurements' do
      expect(summary.total_volume).to eq(BigDecimal('0.003'))
      expect(summary.total_weight).to eq(BigDecimal('6'))
    end

    it 'counts no cartons' do
      expect(summary.total_cartons).to eq(0)
    end

    # The numbers stay usable; the flag says why they are partial.
    it 'reports itself incomplete' do
      expect(summary).not_to be_complete
    end
  end

  # The merchant recorded the carton's own weight; leaving it out of a
  # summary that calls itself complete loses the packaging from the load.
  it 'counts the empty carton weight when no gross weight is declared' do
    variant = Spree::Variant.create!(
      product: spree_products(:cap),
      sku: 'SKU-2',
      prices: [{ currency: 'USD', amount: 19.99 }],
      units_per_carton: 12,
      carton_package_type: tared_carton,
      carton_weight: nil,
      weight: 1,
      weight_unit: 'kg'
    )

    summary = summary_for([[variant, 12]])

    expect(summary.total_weight).to eq(BigDecimal('12.4'))
  end

  it 'trusts a declared gross weight, which already includes the box' do
    variant = Spree::Variant.create!(
      product: spree_products(:cap),
      sku: 'SKU-3',
      prices: [{ currency: 'USD', amount: 19.99 }],
      units_per_carton: 12,
      carton_package_type: tared_carton,
      carton_weight: 10,
      weight: 1,
      weight_unit: 'kg'
    )

    expect(summary_for([[variant, 12]]).total_weight).to eq(BigDecimal('10'))
  end

  it 'is incomplete when any single line is unmeasured' do
    loose = spree_variants(:large_mug).tap { |variant| variant.update!(width: 10, height: 10, depth: 10, dimensions_unit: 'cm') }

    expect(summary_for([[packed_variant, 12], [loose, 1]])).not_to be_complete
  end

  describe 'pallet counting' do
    it 'reports nothing when a carton-bearing line does not say how it stacks' do
      unstacked = Spree::Variant.create!(
        product: spree_products(:cap),
        sku: 'SKU-4',
        prices: [{ currency: 'USD', amount: 19.99 }],
        units_per_carton: 6,
        carton_package_type: carton,
        cartons_per_pallet: nil
      )

      expect(summary_for([[packed_variant, 12], [unstacked, 6]]).total_pallets).to be_nil
    end

    it 'reports nothing when nothing is packed in cartons at all' do
      loose = spree_variants(:large_mug).tap { |variant| variant.update!(width: 10, height: 10, depth: 10) }

      expect(summary_for([[loose, 2]]).total_pallets).to be_nil
    end
  end

  # A client prints these strings beside "CBM" and "kg". BigDecimal's
  # default renders 0.06 as "0.6e-1".
  describe 'the serialized numbers' do
    it 'writes plain decimals, never engineering notation' do
      json = summary_for([[packed_variant, 24]]).as_json

      expect(json['total_volume']).to eq('0.06')
      expect(json['lines'].first['volume']).to eq('0.06')
    end
  end

  # The merchant recorded what a packed carton weighs. That is a better
  # answer than the loose goods' weight even when nobody measured the
  # carton's sides.
  it 'uses a declared carton weight even when the carton is unmeasured' do
    unmeasured_carton = Spree::PackageType.create!(
      name: 'Package type 1',
      store: store,
      kind: 'carton',
      length: nil,
      width: nil,
      height: nil
    )
    variant = Spree::Variant.create!(
      product: spree_products(:cap),
      sku: 'SKU-5',
      prices: [{ currency: 'USD', amount: 19.99 }],
      units_per_carton: 12,
      carton_weight: 10,
      weight_unit: 'kg',
      weight: 0.2,
      carton_package_type: unmeasured_carton
    )

    summary = summary_for([[variant, 24]])

    expect(summary.total_weight).to eq(BigDecimal('20'))
    expect(summary).not_to be_complete
  end

  describe 'freezing and rebuilding' do
    it 'round-trips through its serialized form' do
      original = summary_for([[packed_variant, 24]])
      rebuilt = described_class.from_metadata(original.as_json)

      expect(rebuilt.total_units).to eq(original.total_units)
      expect(rebuilt.total_cartons).to eq(original.total_cartons)
      expect(rebuilt.total_pallets).to eq(original.total_pallets)
      expect(rebuilt.total_volume).to eq(original.total_volume)
      expect(rebuilt.total_weight).to eq(original.total_weight)
      expect(rebuilt).to be_complete
    end

    it 'answers nil for an absent snapshot' do
      expect(described_class.from_metadata(nil)).to be_nil
    end

    # A snapshot outlives the code that wrote it by design, so a key this
    # version no longer knows must read as absent rather than raise on every
    # historical order the moment it is serialized.
    it 'ignores keys it no longer declares' do
      json = summary_for([[packed_variant, 12]]).as_json
      json['lines'].first['retired_field'] = 'whatever'

      expect { described_class.from_metadata(json) }.not_to raise_error
    end
  end

  describe '.merge' do
    # Each part rounded its own carton count up, so adding them reports a
    # part-empty carton twice and can invent a whole pallet.
    it 're-derives the counts from the combined units rather than adding them' do
      split = [summary_for([[packed_variant, 3]]), summary_for([[packed_variant, 9]])]

      merged = described_class.merge(split)

      expect(merged.total_units).to eq(12)
      expect(merged.total_cartons).to eq(1)
      expect(merged.total_pallets).to eq(1)
      # Adding two part-full cartons' volumes reports space the combined
      # shipment does not take, which would misprice a volume tier.
      expect(merged.total_volume).to eq(BigDecimal('0.03'))
    end

    # Goods scale with units and sum correctly; the packaging scales with
    # cartons, and a carton the merge collapses must give its share back.
    it 're-derives a declared gross weight from the recombined cartons' do
      heavy = Spree::Variant.create!(
        product: spree_products(:cap),
        sku: 'SKU-6',
        prices: [{ currency: 'USD', amount: 19.99 }],
        units_per_carton: 12,
        carton_package_type: carton,
        carton_weight: 10,
        weight_unit: 'kg'
      )
      merged = described_class.merge([summary_for([[heavy, 3]]), summary_for([[heavy, 9]])])

      expect(merged.total_cartons).to eq(1)
      expect(merged.total_weight).to eq(BigDecimal('10'))
    end

    it 'counts a collapsed carton tare once, while the goods keep summing' do
      variant = Spree::Variant.create!(
        product: spree_products(:cap),
        sku: 'SKU-7',
        prices: [{ currency: 'USD', amount: 19.99 }],
        units_per_carton: 12,
        carton_package_type: tared_carton,
        carton_weight: nil,
        weight: 1,
        weight_unit: 'kg'
      )
      merged = described_class.merge([summary_for([[variant, 3]]), summary_for([[variant, 9]])])

      expect(merged.total_weight).to eq(BigDecimal('12.4'))
    end

    # A snapshot frozen before the component existed carries no
    # weight_per_carton; it must keep the old plain sum, not raise or guess.
    it 'keeps the plain sum for snapshots that predate the component' do
      old_line = { 'units' => 3, 'cartons' => 1, 'units_per_carton' => 12,
                   'weight' => '10.0', 'volume' => '0.03', 'complete' => true }
      halves = [described_class.from_metadata({ 'lines' => [old_line] }),
                described_class.from_metadata({ 'lines' => [old_line.merge('units' => 9)] })]

      expect(described_class.merge(halves).total_weight).to eq(BigDecimal('20'))
    end

    it 'keeps distinct variants as separate lines' do
      other = Spree::Variant.create!(
        product: spree_products(:cap),
        sku: 'SKU-8',
        prices: [{ currency: 'USD', amount: 19.99 }],
        units_per_carton: 6,
        carton_package_type: carton
      )
      merged = described_class.merge([summary_for([[packed_variant, 12]]), summary_for([[other, 6]])])

      expect(merged.lines.length).to eq(2)
      expect(merged.total_cartons).to eq(2)
    end

    it 'is incomplete when any part was' do
      loose = spree_variants(:large_mug).tap { |variant| variant.update!(width: 10, height: 10, depth: 10, dimensions_unit: 'cm') }

      merged = described_class.merge([summary_for([[packed_variant, 12]]), summary_for([[loose, 1]])])

      expect(merged).not_to be_complete
    end
  end

  describe 'having nothing to report' do
    it 'is empty for a cart with nothing in it' do
      expect(summary_for([])).to be_empty
    end

    # A retail catalog nobody measured would otherwise report a shipment of
    # zero cartons taking up no space, which reads as a measured empty load
    # rather than an unmeasured one.
    it 'is empty when the goods carry no measurements at all' do
      unmeasured = spree_variants(:scarf)

      expect(summary_for([[unmeasured, 3]])).to be_empty
    end

    it 'is not empty once anything is measured' do
      measured = spree_variants(:large_mug).tap { |variant| variant.update!(width: 10, height: 10, depth: 10, dimensions_unit: 'cm') }

      expect(summary_for([[measured, 1]])).not_to be_empty
    end
  end
end
