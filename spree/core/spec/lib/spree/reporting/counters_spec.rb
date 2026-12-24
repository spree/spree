require 'spec_helper'

RSpec.describe Spree::Reporting::Counters do
  use_record_fixtures

  let(:store) { @default_store }

  def evaluate(**options)
    described_class.new(store: store, **options).to_a.index_by(&:key)
  end

  it 'evaluates every registered counter, carrying its key and link but no copy' do
    results = evaluate

    expect(results.keys).to eq(
      %w[orders_to_fulfill payments_to_collect open_returns open_exchanges open_claims low_stock_items out_of_stock_items]
    )
    expect(results['out_of_stock_items'].link).to eq(
      'resource' => 'inventory',
      'filters' => [{ 'field' => 'stock_status', 'operator' => 'in', 'value' => 'out_of_stock_overall' }]
    )
    expect(results['orders_to_fulfill'].nav).to eq('orders')
    expect(results['orders_to_fulfill'].link).to eq(
      'resource' => 'orders',
      'filters' => [{ 'field' => 'fulfillment_status', 'operator' => 'in', 'value' => 'unfulfilled' }]
    )
    expect(results.values.map(&:value)).to all(be_a(Integer))
  end

  it 'keeps only the counters the caller may read' do
    results = evaluate(allowed: ->(counter) { counter.key_scope == 'read_stock' })

    expect(results.keys).to eq(%w[low_stock_items out_of_stock_items])
  end

  # The dashboard owns every string it shows, so a counter travels as a key
  # and a number — never as text the interface would have to render in
  # whatever locale the request happened to carry.
  it 'sends no copy for the client to have to override' do
    registry = Spree::Reporting::Registry.new
    registry.counter :flagged_orders, count: ->(_store, channel:) { 7 }

    result = described_class.new(store: store, registry: registry).to_a.first
    expect(result.key).to eq('flagged_orders')
    expect(result.value).to eq(7)
    expect(result).not_to respond_to(:label)
    expect(result).not_to respond_to(:description)
  end

  context 'with orders' do
    without_record_fixtures

    let!(:ready_order) { place_order(payment_status: 'paid', fulfillment_status: 'unfulfilled') }
    let!(:balance_due_order) { place_order(payment_status: 'authorized', fulfillment_status: 'fulfilled') }

    def place_order(**attributes)
      Spree::Order.create!(
        store: store,
        email: 'buyer@example.com',
        status: 'placed',
        completed_at: Time.current,
        **attributes
      )
    end

    it 'counts orders to fulfill and payments to collect' do
      results = evaluate
      expect(results['orders_to_fulfill'].value).to eq(1)
      expect(results['payments_to_collect'].value).to eq(1)
    end

    it 'narrows order counts to a channel' do
      channel = Spree::Channel.create!(name: 'Channel 1', code: 'channel-1', store: store)
      place_order(channel: channel, payment_status: 'paid', fulfillment_status: 'unfulfilled')

      results = evaluate(channel: channel)
      expect(results['orders_to_fulfill'].value).to eq(1)
      expect(results['payments_to_collect'].value).to eq(0)
    end
  end

  context 'with post-sale records' do
    let!(:open_return) do
      order = spree_orders(:shipped)
      item = order.fulfillment_items.first
      line = Spree::ReturnLineItem.new(fulfillment_item: item, line_item: item.line_item, variant: item.variant, quantity: 1)
      Spree::Return.create!(order: order, store: store, stock_location: spree_stock_locations(:warehouse), return_line_items: [line])
    end

    it 'counts everything still in flight, and names the nav entry it badges' do
      result = evaluate['open_returns']

      expect(result.value).to eq(1)
      expect(result.nav).to eq('returns')
    end

    it 'counts a received return, which still needs refunding' do
      open_return.update!(status: 'received')

      expect(evaluate['open_returns'].value).to eq(1)
    end

    it 'ignores a refunded return' do
      open_return.update!(status: 'refunded')

      expect(evaluate['open_returns'].value).to eq(0)
    end

    it 'counts exchanges and claims on their own nav entries' do
      expect(evaluate['open_exchanges'].nav).to eq('exchanges')
      expect(evaluate['open_claims'].nav).to eq('claims')
    end

    it 'leaves money owed off the sidebar, where a near-permanent badge would stop informing' do
      expect(evaluate['payments_to_collect'].nav).to be_nil
    end
  end

  context 'with stock levels' do
    without_record_fixtures

    let!(:location) do
      Spree::StockLocation.create!(name: 'Warehouse', country_code: 'US', state_code: 'NY', propagate_all_variants: true)
    end
    let!(:low_stock_product) do
      Spree::Product.create!(
        name: 'Product 1',
        sku: 'PRODUCT-1',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        store: store
      )
    end
    let!(:out_of_stock_product) do
      Spree::Product.create!(
        name: 'Product 2',
        sku: 'PRODUCT-2',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        store: store
      )
    end
    let(:low_stock_level) { low_stock_product.default_variant.stock_levels.first }

    before { low_stock_level.update!(count_on_hand: 3) }

    it 'counts what is running low and what has run out' do
      results = evaluate
      expect(results['low_stock_items'].value).to eq(1)
      expect(results['out_of_stock_items'].value).to eq(1)
    end

    # The Inventory page reads what a customer could still buy, so the counter
    # has to as well — otherwise the number and the list it opens disagree.
    it 'counts allocated stock as gone, the way the Inventory page does' do
      low_stock_level.update!(count_on_hand: 50, allocated_count: 50)

      results = evaluate
      expect(results['low_stock_items'].value).to eq(0)
      expect(results['out_of_stock_items'].value).to eq(2)
    end

    it 'reads the low stock threshold from the store' do
      stub_store_preferences(store, low_stock_threshold: 2)

      expect(evaluate['low_stock_items'].value).to eq(0)
    end

    it 'turns the low stock warning off at a threshold of zero' do
      stub_store_preferences(store, low_stock_threshold: 0)

      expect(evaluate['low_stock_items'].value).to eq(0)
    end

    it 'links each count to the Inventory page filtered to exactly those rows' do
      expect(evaluate['low_stock_items'].link).to eq(
        'resource' => 'inventory',
        'filters' => [{ 'field' => 'stock_status', 'operator' => 'in', 'value' => 'low_stock_overall' }]
      )
    end

    # The filter the link carries must list exactly the variants counted.
    it 'agrees with the Inventory page filter it links to' do
      Spree::Current.store = store
      results = evaluate

      expect(Spree::StockLevel.for_store(store).with_stock_status('low_stock_overall').distinct.count(:variant_id)).
        to eq(results['low_stock_items'].value)
      expect(Spree::StockLevel.for_store(store).with_stock_status('out_of_stock_overall').distinct.count(:variant_id)).
        to eq(results['out_of_stock_items'].value)
    ensure
      Spree::Current.store = nil
    end

    context 'when a variant is stocked at another location' do
      let(:second_location) do
        Spree::StockLocation.create!(
          name: 'Location 1',
          country_code: 'US',
          state_code: 'NY',
          active: true,
          backorderable_default: true,
          propagate_all_variants: false
        )
      end

      before do
        second_location.stock_level_or_create(out_of_stock_product.default_variant).update_columns(count_on_hand: 40)
        second_location.stock_level_or_create(low_stock_product.default_variant).update_columns(count_on_hand: 40)
      end

      it 'counts neither as out of stock nor as low, since it can still be sold' do
        results = evaluate
        expect(results['out_of_stock_items'].value).to eq(0)
        expect(results['low_stock_items'].value).to eq(0)
      end
    end

    it 'counts each variant once, however many locations hold none of it' do
      Spree::StockLocation.create!(
        name: 'Location 2',
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false
      ).stock_level_or_create(out_of_stock_product.default_variant)

      expect(evaluate['out_of_stock_items'].value).to eq(1)
    end
  end
end
