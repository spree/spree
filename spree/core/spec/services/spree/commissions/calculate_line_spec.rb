require 'spec_helper'

RSpec.describe Spree::Commissions::CalculateLine do
  use_record_fixtures

  subject(:calculate) { described_class }

  let(:store) { @default_store }
  let(:seller) { spree_sellers(:northwind) }
  let(:order) { spree_orders(:empty).tap { |order| order.update!(currency: 'USD') } }
  let(:line_item) { Spree::LineItem.create!(order: order, price: 100, quantity: 1, variant: spree_variants(:shirt)) }
  let(:rate) { Spree::CommissionRate.create!(name: 'Commission rate 1', store: store, kind: 'percentage', value: 10) }

  def call(**overrides)
    calculate.call(
      { rate: rate, seller: seller, order: order, line_item: line_item,
        commission_tax: Spree::CommissionTax.untaxed }.merge(overrides)
    ).value
  end

  it 'charges a percentage of the item' do
    expect(call.amount).to eq(10)
  end

  it 'charges a percentage of every unit sold' do
    three = Spree::LineItem.create!(order: order, price: 100, quantity: 3, variant: spree_variants(:cap))

    expect(call(line_item: three).amount).to eq(30)
  end

  # Charging a flat fee once per line would let the shopper set the fee: three
  # cameras in one line would earn a third of three bought one at a time.
  it 'charges a flat fee for every unit sold' do
    three = Spree::LineItem.create!(order: order, price: 100, quantity: 3, variant: spree_variants(:cap))
    fixed = Spree::CommissionRate.create!(name: 'Flat fee', store: store, kind: 'fixed', amounts: { 'USD' => 2.5 })

    expect(call(rate: fixed, line_item: three).amount).to eq(7.5)
  end

  # The invariant behind charging per unit: what the marketplace earns is a
  # property of the sale, not of how the shopper happened to group their cart.
  it 'earns the same whether units share a line or not' do
    fixed = Spree::CommissionRate.create!(name: 'Flat fee', store: store, kind: 'fixed', amounts: { 'USD' => 2.5 })
    together = Spree::LineItem.create!(order: order, price: 100, quantity: 3, variant: spree_variants(:cap))
    separately = Array.new(3) { Spree::LineItem.create!(variant: spree_variants(:shirt), order: order, price: 100, quantity: 1) }

    grouped = call(rate: fixed, line_item: together).amount
    split = separately.sum { |item| call(rate: fixed, line_item: item).amount }

    expect(grouped).to eq(split)
  end

  it 'caps a flat fee that multiplied past the cap' do
    ten = Spree::LineItem.create!(order: order, price: 100, quantity: 10, variant: spree_variants(:cap))
    fixed = Spree::CommissionRate.create!(
      name: 'Flat fee', store: store, kind: 'fixed',
      amounts: { 'USD' => 2.5 }, bounds: { 'USD' => { max_amount: 12 } }
    )

    expect(call(rate: fixed, line_item: ten).amount).to eq(12)
  end

  it 'snapshots the rate that applied' do
    line = call

    expect(line.kind).to eq('percentage')
    expect(line.rate).to eq(10)
    expect(line.commission_rate).to eq(rate)
    expect(line.currency).to eq('USD')
  end

  describe 'the commission base' do
    # The EU rule: the fee is charged on what the seller earned net of the
    # consumer's VAT, because the fee is its own separate supply.
    it 'excludes VAT already inside the price' do
      line_item.update_columns(included_tax_total: 20)

      expect(call.amount).to eq(8)
    end

    it 'counts VAT added on top only when the rate asks for a gross base' do
      line_item.update_columns(additional_tax_total: 20)

      expect(call.amount).to eq(10)
      expect(call(rate: Spree::CommissionRate.create!(
        name: 'Commission rate 2',
        kind: 'percentage',
        tax_inclusive: true,
        store: store,
        value: 10
      )).amount).to eq(12)
    end

    it 'charges on what the customer actually paid, after discounts' do
      line_item.update_columns(taxable_adjustment_total: -40)

      expect(call.amount).to eq(6)
    end

    it 'never pays the seller a commission when a discount exceeds the item' do
      line_item.update_columns(taxable_adjustment_total: -500)

      expect(call.amount).to eq(0)
    end
  end

  describe 'floor and cap' do
    it 'lifts a commission to the floor' do
      floored = Spree::CommissionRate.create!(
        name: 'Commission rate 3',
        kind: 'percentage',
        store: store,
        value: 1,
        bounds: { 'USD' => { min_amount: 5 } }
      )

      expect(call(rate: floored).amount).to eq(5)
    end

    it 'holds a commission to the cap' do
      capped = Spree::CommissionRate.create!(
        name: 'Commission rate 4',
        kind: 'percentage',
        store: store,
        value: 50,
        bounds: { 'USD' => { max_amount: 20 } }
      )

      expect(call(rate: capped).amount).to eq(20)
    end

    # Each bound holds only where it was written. Charging a euro sale against
    # a dollar cap would apply a number nobody agreed to, and skipping the sale
    # would read a cap on one currency as a refusal to earn on the others.
    it 'leaves a sale unbounded in a currency the rate set no bounds for' do
      allow_any_instance_of(Spree::Store).to receive(:supported_currencies_list).
        and_return([::Money::Currency.find('USD'), ::Money::Currency.find('EUR')])
      capped = Spree::CommissionRate.create!(
        name: 'Commission rate 5',
        kind: 'percentage',
        store: store,
        value: 50,
        bounds: { 'USD' => { max_amount: 20 } }
      )
      euro_order = spree_orders(:other_empty).tap { |order| order.update!(currency: 'EUR') }
      euro_item = Spree::LineItem.create!(
        order: euro_order,
        price: 100,
        quantity: 1,
        currency: 'EUR',
        variant: spree_variants(:cap)
      )

      expect(call(rate: capped, order: euro_order, line_item: euro_item).amount).to eq(50)
    end

    it 'applies each currency its own cap' do
      allow_any_instance_of(Spree::Store).to receive(:supported_currencies_list).
        and_return([::Money::Currency.find('USD'), ::Money::Currency.find('EUR')])
      capped = Spree::CommissionRate.create!(
        name: 'Commission rate 6',
        kind: 'percentage',
        store: store,
        value: 50,
        bounds: { 'USD' => { max_amount: 20 }, 'EUR' => { max_amount: 30 } }
      )
      euro_order = spree_orders(:other_empty).tap { |order| order.update!(currency: 'EUR') }
      euro_item = Spree::LineItem.create!(
        order: euro_order,
        price: 100,
        quantity: 1,
        currency: 'EUR',
        variant: spree_variants(:cap)
      )

      expect(call(rate: capped).amount).to eq(20)
      expect(call(rate: capped, order: euro_order, line_item: euro_item).amount).to eq(30)
    end
  end

  describe 'tax on the commission' do
    # The headline EU behaviour: VAT is charged on the marketplace's fee as a
    # separate B2B supply, on top of it rather than out of it.
    it 'adds tax on top of the fee and totals the two' do
      line = call(commission_tax: Spree::CommissionTax.new(rate: 0.21))

      expect(line.amount).to eq(10)
      expect(line.tax_amount).to eq(2.1)
      expect(line.total).to eq(12.1)
    end

    it 'leaves the fee alone when nothing taxes it' do
      line = call(commission_tax: Spree::CommissionTax.untaxed)

      expect(line.tax_amount).to eq(0)
      expect(line.total).to eq(10)
    end

    it 'prefers an explicit rate override to anything the tax engine says' do
      overridden = Spree::CommissionRate.create!(
        name: 'Commission rate 7',
        kind: 'percentage',
        store: store,
        value: 10,
        commission_tax_rate: 0.19
      )
      # Stubbed on the class: the order builds a fresh provider per call, so
      # stubbing one returned instance would leave the real engine in play and
      # pass for the wrong reason.
      allow_any_instance_of(Spree::TaxProvider::Internal).to receive(:service_tax_rate).and_return(0.21)

      expect(call(rate: overridden, commission_tax: nil).tax_amount).to eq(1.9)
    end

    it 'falls back to the store default when neither the rate nor the engine answers' do
      stub_store_preferences(store, default_commission_tax_rate: 0.2)
      allow_any_instance_of(Spree::TaxProvider::Internal).to receive(:service_tax_rate).and_return(nil)

      expect(call(commission_tax: nil).tax_amount).to eq(2)
    end
  end

  describe 'rounding' do
    it 'rounds each part half-up to the currency, then sums them' do
      odd = Spree::CommissionRate.create!(name: 'Commission rate 8', kind: 'percentage', store: store, value: 3.33)
      line = call(rate: odd, commission_tax: Spree::CommissionTax.new(rate: 0.21))

      # 100 * 3.33% = 3.33; 3.33 * 21% = 0.6993 -> 0.70
      expect(line.amount).to eq(3.33)
      expect(line.tax_amount).to eq(0.7)
      expect(line.total).to eq(4.03)
    end

    # A currency with no minor unit rounds to whole units, so a marketplace
    # billing in yen never writes a fraction of one.
    it 'follows the currency to its own minor unit' do
      allow_any_instance_of(Spree::Store).to receive(:supported_currencies_list).
        and_return([::Money::Currency.find('USD'), ::Money::Currency.find('JPY')])
      yen_order = spree_orders(:other_empty).tap { |order| order.update!(currency: 'JPY') }
      yen_item = Spree::LineItem.create!(
        order: yen_order,
        price: 1000,
        quantity: 1,
        currency: 'JPY',
        variant: spree_variants(:cap)
      )
      odd = Spree::CommissionRate.create!(name: 'Commission rate 9', kind: 'percentage', store: store, value: 3.33)

      line = call(rate: odd, order: yen_order, line_item: yen_item)

      expect(line.amount).to eq(33)
    end
  end

  it 'commissions a delivery when handed a fulfillment' do
    fulfillment = Spree::Fulfillment.create!(order: order, cost: 50, stock_location: spree_stock_locations(:warehouse))

    line = call(line_item: nil, fulfillment: fulfillment)

    expect(line.amount).to eq(5)
    expect(line.fulfillment).to eq(fulfillment)
    expect(line.line_item).to be_nil
  end

  it 'refuses to price nothing' do
    expect(calculate.call(rate: rate, seller: seller, order: order)).to be_failure
  end

  # Both would silently commission the item and drop the delivery.
  it 'refuses to price an item and a delivery at once' do
    result = calculate.call(rate: rate, seller: seller, order: order,
                            line_item: line_item, fulfillment: spree_fulfillments(:empty_parcel))

    expect(result).to be_failure
  end
end
