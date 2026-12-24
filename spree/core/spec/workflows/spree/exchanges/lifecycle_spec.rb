require 'spec_helper'

RSpec.describe 'Spree::Exchanges workflows' do
  use_record_fixtures

  let(:store) { @default_store }
  let(:order) { spree_orders(:shipped_pair) }
  let(:fulfillment_item) { order.fulfillment_items.first }
  let(:replacement) do
    Spree::Variant.create!(
      sku: 'SKU-1',
      prices: [{ currency: 'USD', amount: 19.99 }],
      product: fulfillment_item.variant.product
    )
  end

  before { Spree.hooks.clear! }
  after { Spree.hooks.clear! }

  def create_exchange(**overrides)
    Spree::Exchanges::Create.call(
      order: order,
      items: [{ fulfillment_item: fulfillment_item, new_variant: replacement, quantity: 1 }],
      **overrides
    )
  end

  # An exchange of the order's only item, past the steps before the one under test.
  def exchange_for(order, received_quantity: 0, **attributes)
    returned = order.fulfillment_items.sole
    Spree::Exchange.create!(
      store: store,
      order: order,
      stock_location: spree_stock_locations(:warehouse),
      approved_at: Time.current,
      exchange_line_items: [
        Spree::ExchangeLineItem.new(
          fulfillment_item: returned,
          line_item: returned.line_item,
          original_variant: returned.variant,
          new_variant: Spree::Variant.create!(
            sku: "SWAP-#{order.number}",
            prices: [{ currency: 'USD', amount: 19.99 }],
            product: returned.variant.product
          ),
          quantity: 1,
          received_quantity: received_quantity
        )
      ],
      **attributes
    )
  end

  def received_exchange
    exchange_for(spree_orders(:shipped), status: 'received', received_at: Time.current, received_quantity: 1)
  end

  describe Spree::Exchanges::Create do
    it 'opens a requested exchange' do
      result = create_exchange

      expect(result).to be_success
      expect(result.value).to be_requested
      expect(result.value.exchange_line_items.count).to eq(1)
    end

    it 'refuses a customer exchange for an item whose fulfillment has not shipped' do
      fulfillment_item.fulfillment.update_columns(status: 'unfulfilled')

      result = create_exchange

      expect(result).to be_failure
      expect(result.error.value).to include('has not shipped yet')
      expect(order.reload.exchanges).to be_empty
    end

    it 'lets staff open an exchange for an item whose fulfillment has not shipped' do
      fulfillment_item.fulfillment.update_columns(status: 'unfulfilled')

      expect(create_exchange(created_by: spree_admin_users(:admin))).to be_success
    end

    # The credit an exchange pays is priced on its quantity, so a quantity
    # above what shipped would pay for goods nobody bought.
    it 'refuses more units than were shipped' do
      result = Spree::Exchanges::Create.call(
        order: order,
        items: [{ fulfillment_item: fulfillment_item, new_variant: replacement, quantity: fulfillment_item.quantity + 1 }]
      )

      expect(result).to be_failure
      expect(order.reload.exchanges).to be_empty
    end

    it 'refuses units that were already returned' do
      Spree::Returns::Create.call(order: order, items: [{ fulfillment_item: fulfillment_item, quantity: fulfillment_item.quantity }])

      expect(create_exchange).to be_failure
    end

    it 'refuses a single request naming the same units twice' do
      item = { fulfillment_item: fulfillment_item, new_variant: replacement, quantity: fulfillment_item.quantity }

      expect(Spree::Exchanges::Create.call(order: order, items: [item, item])).to be_failure
    end

    it 'refuses a replacement that cannot be sold' do
      allow_any_instance_of(Spree::Variant).to receive(:purchasable?).and_return(false)

      expect(create_exchange).to be_failure
    end

    it "refuses a replacement the order's market may not buy" do
      replacement.product.update!(market_availability: 'all_except', market_ids: [order.market.id])

      expect(create_exchange).to be_failure
      expect(order.reload.exchanges).to be_empty
    end

    it 'refuses an order that was never completed' do
      cart_order = spree_orders(:empty)

      expect(Spree::Exchanges::Create.call(order: cart_order, items: [])).to be_failure
    end

    it 'lets a validate handler veto' do
      Spree.hooks.register('exchanges.create.validate') { |flow| flow.reject!('no exchanges') }

      result = create_exchange

      expect(result).to be_failure
      expect(order.reload.exchanges).to be_empty
    end
  end

  describe Spree::Exchanges::Approve do
    it 'approves a requested exchange' do
      exchange = create_exchange.value

      result = Spree::Exchanges::Approve.call(exchange: exchange)

      expect(result).to be_success
      expect(result.value).to be_approved
    end
  end

  describe Spree::Exchanges::Receive do
    let(:exchange) { exchange_for(spree_orders(:shipped), status: 'approved') }

    it 'receives and restocks the returned variant' do
      line = exchange.exchange_line_items.first
      stock_level = exchange.stock_location.stock_level_or_create(line.original_variant)

      expect { Spree::Exchanges::Receive.call(exchange: exchange) }.
        to change { stock_level.reload.count_on_hand }.by(line.quantity)

      expect(exchange.reload).to be_received
    end

    it 'does not restock what came back damaged' do
      line = exchange.exchange_line_items.first
      stock_level = exchange.stock_location.stock_level_or_create(line.original_variant)

      Spree::Exchanges::Receive.call(
        exchange: exchange,
        items: [{ exchange_line_item: line, quantity: 1, resellable: false }]
      )

      expect(stock_level.reload.count_on_hand).to eq(stock_level.count_on_hand)
      expect(line.reload.resellable).to be(false)
    end

    it 'receives a line in parts, restocking only what can be resold' do
      line = exchange.exchange_line_items.first
      line.update!(quantity: 2)
      stock_level = exchange.stock_location.stock_level_or_create(line.original_variant)

      Spree::Exchanges::Receive.call(exchange: exchange, items: [{ exchange_line_item: line, quantity: 1, resellable: false }])

      expect { Spree::Exchanges::Receive.call(exchange: exchange.reload) }.
        to change { stock_level.reload.count_on_hand }.by(1)
      expect([line.reload.received_quantity, line.resellable_quantity]).to eq([2, 1])
    end
  end

  describe Spree::Exchanges::Fulfill do
    let(:exchange) { received_exchange }

    it 'refuses an exchange that has not been received' do
      approved = exchange_for(spree_orders(:other_shipped), status: 'approved')

      expect(Spree::Exchanges::Fulfill.call(exchange: approved)).to be_failure
    end

    # Settling tax writes outside the transaction a refused replacement rolls
    # back, so the refusal has to come first.
    it 'refuses before settling tax while another change to the order is open' do
      Spree::OrderChanges::Begin.call(order: exchange.order)
      expect_any_instance_of(Spree::Exchange).not_to receive(:settle_tax!)

      result = Spree::Exchanges::Fulfill.call(exchange: exchange)

      expect(result.error.value).to eq(:order_change_in_progress)
      expect(exchange.reload).to be_received
    end

    it 'creates a replacement fulfillment and marks it fulfilled' do
      exchange.exchange_line_items.each do |line|
        line.new_variant.stock_levels.first&.set_count_on_hand(10)
      end

      result = Spree::Exchanges::Fulfill.call(exchange: exchange)

      expect(result).to be_success
      expect(result.value).to be_fulfilled
      expect(exchange.order_changes.sole.actions.map(&:kind)).to all(eq('add_fulfillment'))
    end

    # A receipt for a unit still due can land between pricing the
    # replacements and settling them. Settling on the old count would restock
    # that unit with no replacement sent, on an exchange that can no longer
    # receive it.
    it 'refuses to settle when a receipt changed the received counts mid-fulfillment' do
      line = exchange.exchange_line_items.first
      line.new_variant.stock_levels.first&.set_count_on_hand(10)
      Spree.hooks.register('exchanges.fulfill.validate') do |_flow|
        Spree::ExchangeLineItem.where(id: line.id).update_all(received_quantity: line.received_quantity.to_i + 1)
      end

      result = Spree::Exchanges::Fulfill.call(exchange: exchange)

      expect(result).to be_failure
      expect(result.error.to_s).to include('changed while this exchange was being fulfilled')
      expect(exchange.reload).to be_received
      expect(exchange.order.fulfillments.reload.flat_map(&:variants)).not_to include(line.new_variant)
    end

    # An unallocated replacement looks exactly like a fulfillment created before
    # typed movements, so dispatch ships it without writing anything and the
    # goods leave the shelf untouched.
    it 'promises the replacement stock so dispatch has something to convert' do
      line = exchange.exchange_line_items.first
      line.new_variant.stock_levels.first&.set_count_on_hand(10)

      result = Spree::Exchanges::Fulfill.call(exchange: exchange)
      replacement = result.value.order.fulfillments.detect { |f| f.variants.include?(line.new_variant) }

      expect(replacement.allocated_quantities[line.new_variant.id]).to eq(1)
      expect(replacement.stock_movements.allocated.sum(:quantity)).to eq(1)
    end

    # The coordinator packs a copy of each unit it is handed, so the unit
    # handed to it must not be saved as well.
    it 'flags the replacement and leaves no unit outside a fulfillment' do
      line = exchange.exchange_line_items.first
      line.new_variant.stock_levels.first&.set_count_on_hand(10)

      Spree::Exchanges::Fulfill.call(exchange: exchange)
      units = exchange.order.fulfillment_items.reload.where(variant: line.new_variant)

      expect(units.sum(:quantity)).to eq(1)
      expect(units).to all(have_attributes(replacement: true, fulfillment_id: be_present))
    end

    it 'adds a unit when the exchanged line is raised afterwards' do
      line = exchange.exchange_line_items.first
      line_item = line.line_item
      [line.new_variant, line_item.variant].each { |variant| variant.stock_levels.first&.set_count_on_hand(10) }
      Spree::Exchanges::Fulfill.call(exchange: exchange)
      original_fulfillments = exchange.order.fulfillments.reload.to_a
      quantity = line_item.reload.quantity + 1

      result = Spree::Orders::Update.call(
        order: exchange.order.reload,
        params: { items: [{ variant_id: line_item.variant_id, quantity: quantity }] }
      )

      expect(result).to be_success
      expect(line_item.fulfillment_items.reload.reject(&:replacement?).sum(&:quantity)).to eq(quantity)
      expect(exchange.order.fulfillments.reload).to include(*original_fulfillments)
    end

    # The guard only matters when money moves: a cheaper replacement owes the
    # customer the difference, and an unrecognised method would otherwise fall
    # through to the gateway instead of store credit.
    context 'when the replacement is cheaper, so a credit is due' do
      let(:cheap_exchange) do
        exchange.exchange_line_items.each do |line|
          line.new_variant.stock_levels.first&.set_count_on_hand(10)
          line.new_variant.prices.first&.update!(amount: 1)
        end
        exchange
      end

      it 'refuses an unknown refund method' do
        result = Spree::Exchanges::Fulfill.call(exchange: cheap_exchange, refund_method: 'crypto')

        expect(result).to be_failure
        expect(result.error.value[:base].join).to include('original_payment')
      end

      # An order whose payment was only authorized has nothing to refund to.
      it 'stays received when the order has no captured payment to refund' do
        cheap_exchange.order.payments.update_all(status: 'pending')

        result = Spree::Exchanges::Fulfill.call(exchange: cheap_exchange, refund_method: 'original_payment')

        expect(result.error.value).to eq(:no_refundable_payments)
        expect(cheap_exchange.reload).to be_received
        expect(cheap_exchange.order.fulfillment_items.where(replacement: true)).to be_empty
      end

      # Only the units that came back are replaced, so only they are credited.
      it 'credits only the units that were received' do
        line = cheap_exchange.exchange_line_items.first
        line.update_columns(quantity: 2, received_quantity: 1)
        per_unit = (line.line_item.amount / line.line_item.quantity) - line.new_variant.price_in(line.currency).amount

        Spree::Exchanges::Fulfill.call(exchange: cheap_exchange, refund_method: 'store_credit')

        expect(Spree::StoreCredit.find_by(originator: cheap_exchange).amount).to eq(per_unit)
      end

      it 'accepts store credit' do
        result = Spree::Exchanges::Fulfill.call(exchange: cheap_exchange, refund_method: 'store_credit')

        expect(result).to be_success
        # Credit writes no refund row, so naming the order is the only way the
        # order can tell it gave anything back.
        expect(Spree::StoreCredit.find_by(originator: cheap_exchange).refunded_order).to eq(cheap_exchange.order)
      end
    end
  end

  describe Spree::Exchanges::Cancel do
    it 'cancels before the goods arrive' do
      exchange = create_exchange.value

      expect(Spree::Exchanges::Cancel.call(exchange: exchange).value).to be_canceled
    end

    it 'refuses once received' do
      received = received_exchange

      expect(Spree::Exchanges::Cancel.call(exchange: received)).to be_failure
    end
  end

  # V-3725: the swap credits the tax paid on what came back and taxes the
  # replacement as a new sale, so the difference that settles includes tax.
  describe 'settling the tax on both halves of the swap' do
    let(:order) do
      spree_orders(:shipped).tap do |order|
        order.line_items.sole.update!(price: 25)
        order.recalculate_totals!
      end
    end
    let(:line_item) { order.line_items.first }

    before do
      Spree::TaxLine.create!(
        provider_id: 'internal',
        order: order,
        line_item: line_item,
        amount: 2.5,
        rate: 0.1,
        label: 'Sales tax 10%'
      )
      order.recalculate_totals!
      Spree::TaxRate.create!(
        name: 'Tax Rate 1',
        country_code: order.tax_address.country.iso,
        amount: 0.1,
        tax_category: replacement.tax_category
      )
      order.payments.completed.first.update_column(:amount, 500)
      replacement.stock_levels.first&.set_count_on_hand(10)
      allow_any_instance_of(Spree::Refund).to receive(:perform!).and_return(true)
    end

    def received_exchange_at(price)
      replacement.prices.first.update!(amount: price)
      exchange = create_exchange.value
      Spree::Exchanges::Approve.call(exchange: exchange)
      Spree::Exchanges::Receive.call(exchange: exchange)
      exchange.reload
    end

    it 'prices both halves with their tax' do
      line = received_exchange_at(20).exchange_line_items.first

      expect(line.original_price).to eq(27.5)
      expect(line.new_variant_price).to eq(22)
      expect(line.price_difference).to eq(-5.5)
    end

    it 'refunds a cheaper replacement’s difference with its tax' do
      exchange = received_exchange_at(20)

      Spree::Exchanges::Fulfill.call(exchange: exchange, refund_method: 'original_payment')

      expect(Spree::Refund.find_by(originator: exchange)).to have_attributes(amount: 5.5, tax_amount: 0.5)
    end

    it 'puts what a dearer replacement costs on the order to collect' do
      exchange = received_exchange_at(30)

      expect { Spree::Exchanges::Fulfill.call(exchange: exchange) }.
        to change { order.reload.total }.by(5.5)

      fee = order.fees.sole
      expect(fee).to have_attributes(kind: 'exchange', amount: 5.5, label: "Exchange #{exchange.number}")
      expect(Spree::Refund.where(originator: exchange)).to be_empty
      expect(Spree::StoreCredit.where(originator: exchange)).to be_empty
    end

    # The replacement keeps the deal the customer had on what it replaces.
    it 'swaps a discounted item for one at the same price at no cost' do
      order.discounts.create!(line_item: line_item, label: 'Coupon', amount: -2.5, kind: 'manual', value: 2.5, value_type: 'flat')
      line_item.update_columns(taxable_adjustment_total: -2.5)
      line_item.tax_lines.sole.update_columns(amount: 2.25)
      exchange = received_exchange_at(25)

      Spree::Exchanges::Fulfill.call(exchange: exchange)

      expect(exchange.exchange_line_items.first.price_difference).to eq(0)
      expect(order.fees.reload).to be_empty
      expect(Spree::StoreCredit.where(originator: exchange)).to be_empty
    end

    it 'takes both halves’ tax back when the exchange is canceled' do
      replacement.prices.first.update!(amount: 20)
      exchange = create_exchange.value

      Spree::Exchanges::Cancel.call(exchange: exchange)

      expect(exchange.exchange_line_items.first.tax_lines.reload).to be_empty
    end
  end
end
