require 'spec_helper'

RSpec.describe Spree::Orders::ImportHistorical do
  let(:store) { @default_store }
  let(:import) { create(:orders_import, store: store, status: :processing) }
  let(:product) { create(:product, store: store) }
  let(:variant) { create(:variant, product: product, sku: 'HAT-RED') }
  let(:other_variant) { create(:variant, product: product, sku: 'HAT-BLUE') }

  let(:order_values) do
    {
      number: '#1001',
      source_id: '5551001',
      placed_at: Time.zone.parse('2024-03-01 10:00'),
      email: 'buyer@example.com',
      currency: 'USD',
      payment_status: 'paid',
      fulfillment_status: 'fulfilled',
      shipping_total: BigDecimal('5'),
      total: BigDecimal('45')
    }
  end
  let(:lines) do
    [
      { sku: variant.sku, name: 'Hat - Red', quantity: 2, price: BigDecimal('10') },
      { sku: other_variant.sku, name: 'Hat - Blue', quantity: 1, price: BigDecimal('20') }
    ]
  end

  def import_order(order: order_values, items: lines, **options)
    described_class.call(store: store, import: import, order: order, lines: items, **options)
  end

  def imported_order(**args)
    result = import_order(**args)
    raise "import failed: #{result.error}" if result.failure?

    result.value[:order].reload
  end

  it 'writes a placed order with the money the file states' do
    order = imported_order

    expect(order).to be_placed
    expect(order.number).to eq('1001')
    expect(order.completed_at).to eq(order_values[:placed_at])
    expect(order.line_items.map { |item| [item.variant, item.quantity, item.price] }).to contain_exactly(
      [variant, 2, 10], [other_variant, 1, 20]
    )
    expect(order.item_total).to eq(40)
    expect(order.delivery_total).to eq(5)
    expect(order.total).to eq(45)
    expect(order.channel).to eq(store.default_channel)
    expect(order.market).to eq(store.default_market)
  end

  it 'records the order as paid and fulfilled through the derived statuses' do
    order = imported_order

    expect(order.payment_status).to eq('paid')
    expect(order.fulfillment_status).to eq('fulfilled')
    expect(order.payment_total).to eq(45)
    payment = order.payments.sole
    expect(payment).to be_completed
    expect(payment.payment_method).to be_a(Spree::PaymentMethod::Imported)
    expect(order.fulfillments.sole).to be_fulfilled
  end

  it 'keys the order on its source id for re-imports' do
    order = imported_order(reference_system: 'shopify')

    expect(order.external_id_for('shopify')).to eq('5551001')
  end

  it 'falls back to the number when the file has no source id' do
    order = imported_order(order: order_values.except(:source_id))

    expect(order.external_id_for('import')).to eq('1001')
  end

  it 'moves no stock and publishes nothing' do
    stock_level = variant.stock_levels.first || create(:stock_level, variant: variant, stock_location: store.default_stock_location)
    stock_level.update_columns(count_on_hand: 1)
    published = []
    allow(Spree::Events).to(receive(:publish).and_wrap_original do |method, *args, **kwargs|
      published << args.first
      method.call(*args, **kwargs)
    end)

    imported_order

    expect(stock_level.reload.count_on_hand).to eq(1)
    expect(published).to be_empty
  end

  it 'links an existing customer by email and otherwise keeps a guest order' do
    customer = create(:user, email: 'buyer@example.com')

    expect(imported_order.customer).to eq(customer)
    expect(imported_order(order: order_values.merge(number: '1002', source_id: '2', email: 'other@example.com')).customer).to be_nil
  end

  it 'saves an order with no email and no address' do
    order = imported_order(order: order_values.except(:email))

    expect(order.email).to be_nil
    expect(order.bill_address).to be_nil
    expect(order).to be_imported
    expect(order.update(customer_note: 'Called the customer')).to be(true)
  end

  it 'saves an address that lacks required fields and splits a single name' do
    order = imported_order(order: order_values.merge(ship_address: { name: 'Ada Byron Lovelace', city: 'London', country_code: 'GB' }))

    expect(order.ship_address).to have_attributes(first_name: 'Ada', last_name: 'Byron Lovelace', address1: nil, country_code: 'GB')
  end

  context 'with a line whose SKU matches nothing' do
    let(:lines) { [{ sku: 'GONE-1', name: 'Discontinued scarf', quantity: 1, price: BigDecimal('40') }] }

    it 'creates an archived placeholder product and reuses it for later orders' do
      order = imported_order
      second = imported_order(order: order_values.merge(number: '1002', source_id: '2'))

      placeholder = order.line_items.sole.variant
      expect(placeholder.sku).to eq('GONE-1')
      expect(placeholder.product).to be_archived
      expect(placeholder.product.metadata['imported_placeholder']).to be(true)
      expect(second.line_items.sole.variant).to eq(placeholder)
    end
  end

  context 'with a line that has no SKU' do
    it 'matches a product by name and its variant by option values' do
      option_type = create(:option_type, presentation: 'Size')
      named = create(:product, name: 'Linen Shirt', store: store, option_types: [option_type])
      small = create(:variant, product: named, option_values: [create(:option_value, option_type: option_type, presentation: 'S')])
      create(:variant, product: named, option_values: [create(:option_value, option_type: option_type, presentation: 'M')])

      order = imported_order(
        order: order_values.merge(total: BigDecimal('35')),
        items: [{ name: 'Linen Shirt - S', product_name: 'Linen Shirt', variant_title: 'S', quantity: 1, price: BigDecimal('30') }]
      )

      expect(order.line_items.sole.variant).to eq(small)
    end

    it 'gives an unmatched name its own placeholder' do
      order = imported_order(order: order_values.merge(total: BigDecimal('35')),
                             items: [{ name: 'Mystery box', quantity: 1, price: BigDecimal('30') }])

      expect(order.line_items.sole.variant.product.name).to eq('Mystery box')
    end
  end

  describe 'discounts' do
    it 'writes line discounts per line and only the remainder at order level' do
      order = imported_order(
        order: order_values.merge(discount_code: 'SPRING', discount_total: BigDecimal('8'), total: BigDecimal('37')),
        items: [lines[0].merge(discount: BigDecimal('3')), lines[1].merge(discount: BigDecimal('2'))]
      )

      expect(order.discounts.sum(:amount)).to eq(-8)
      expect(order.line_item_discounts.sum(:amount)).to eq(-5)
      expect(order.fulfillment_discounts.sole.amount).to eq(-3)
      expect(order.discounts.map(&:code).uniq).to eq(['SPRING'])
      expect(order.total).to eq(37)
    end

    it 'fails when the line discounts are more than the order discount total' do
      result = import_order(
        order: order_values.merge(discount_total: BigDecimal('1'), total: BigDecimal('43')),
        items: [lines[0].merge(discount: BigDecimal('2')), lines[1]]
      )

      expect(result).to be_failure
      expect(result.error.to_s).to include('more than the order')
    end
  end

  describe 'taxes' do
    it 'splits an order-level tax across the taxable lines so the parts add up' do
      order = imported_order(
        order: order_values.merge(taxes: [{ name: 'VAT', amount: BigDecimal('10.01') }], total: BigDecimal('55.01'))
      )

      expect(order.line_item_tax_lines.sum(:amount)).to eq(BigDecimal('10.01'))
      expect(order.line_item_tax_lines.map(&:amount)).to contain_exactly(BigDecimal('5.01'), BigDecimal('5'))
      expect(order.additional_tax_total).to eq(BigDecimal('10.01'))
      expect(order.total).to eq(BigDecimal('55.01'))
    end

    it 'leaves lines marked not taxable out of the split' do
      order = imported_order(
        order: order_values.merge(taxes: [{ name: 'VAT', amount: BigDecimal('4') }], total: BigDecimal('49')),
        items: [lines[0].merge(taxable: false), lines[1]]
      )

      expect(order.line_items.find_by(variant: other_variant).tax_lines.sum(:amount)).to eq(4)
    end

    it 'puts the tax on the fulfillment when no line can carry it' do
      order = imported_order(
        order: order_values.merge(taxes: [{ name: 'VAT', amount: BigDecimal('4') }], total: BigDecimal('49')),
        items: lines.map { |line| line.merge(taxable: false) }
      )

      expect(order.fulfillment_tax_lines.sole.amount).to eq(4)
      expect(order.additional_tax_total).to eq(4)
    end

    it 'writes tax included in the prices without adding it to the total' do
      order = imported_order(order: order_values.merge(taxes: [{ name: 'VAT', amount: BigDecimal('6.67') }], tax_included: true))

      expect(order.tax_lines.map(&:included).uniq).to eq([true])
      expect(order.included_tax_total).to eq(BigDecimal('6.67'))
      expect(order.total).to eq(45)
    end
  end

  describe 'reconciliation' do
    it 'fails an order whose parts do not make its total, naming both numbers' do
      result = import_order(order: order_values.merge(total: BigDecimal('50')))

      expect(result).to be_failure
      expect(result.error.to_s).to include('45.0', '50.0')
      expect(Spree::Order.where(number: '1001')).to be_empty
    end

    it 'accepts a difference of one minor unit' do
      expect(import_order(order: order_values.merge(total: BigDecimal('45.01')))).to be_success
    end
  end

  describe 'payments' do
    let(:stripe) { create(:credit_card_payment_method, store: store) }

    it 'records the reference on the mapped method so a refund reaches the provider' do
      order = imported_order(order: order_values.merge(payment_reference: 'pi_123'), payment_method: stripe)

      expect(order.payments.sole).to have_attributes(payment_method: stripe, response_code: 'pi_123')
    end

    it 'records a payment with no reference on the Imported method' do
      order = imported_order(payment_method: stripe)

      expect(order.payments.sole.payment_method).to be_a(Spree::PaymentMethod::Imported)
    end

    it 'records an authorization as pending on the Imported method whatever the mapping' do
      order = imported_order(order: order_values.merge(payment_status: 'authorized', payment_reference: 'pi_1'), payment_method: stripe)

      payment = order.payments.sole
      expect(payment).to be_pending
      expect(payment.payment_method).to be_a(Spree::PaymentMethod::Imported)
      expect(order.payment_status).to eq('authorized')
    end

    it 'records a partial payment for the paid total' do
      order = imported_order(order: order_values.merge(payment_status: 'partially_paid', paid_total: BigDecimal('20')))

      expect(order.payments.sole.amount).to eq(20)
      expect(order.payment_status).to eq('partially_paid')
    end

    it 'fails a partially paid order with no paid total' do
      result = import_order(order: order_values.merge(payment_status: 'partially_paid'))

      expect(result.error.to_s).to include('paid total')
    end

    it 'records a voided payment, which derives no payment status' do
      order = imported_order(order: order_values.merge(payment_status: 'voided'))

      expect(order.payments.sole).to be_void
      expect(order.payment_status).to eq('none')
    end

    it 'records no payment for none' do
      expect(imported_order(order: order_values.merge(payment_status: 'none')).payments).to be_empty
    end

    it 'records a refund without calling a provider' do
      expect_any_instance_of(Spree::PaymentMethod::Imported).not_to receive(:credit)

      order = imported_order(order: order_values.merge(payment_status: 'partially_refunded', refunded_total: BigDecimal('10')))

      expect(order.refunds.sole.amount).to eq(10)
      expect(order.payment_status).to eq('partially_refunded')
    end
  end

  describe 'fulfillments' do
    it 'leaves an unfulfilled order with a pending fulfillment to ship from Spree' do
      order = imported_order(order: order_values.merge(fulfillment_status: 'unfulfilled'))

      expect(order.fulfillments.sole).to be_unfulfilled
      expect(order.fulfillment_status).to eq('unfulfilled')
    end

    it 'splits a partially fulfilled order by the lines marked fulfilled' do
      order = imported_order(
        order: order_values.merge(fulfillment_status: 'partial'),
        items: [lines[0].merge(fulfillment_status: 'fulfilled'), lines[1]]
      )

      shipped, pending = order.fulfillments.partition(&:fulfilled?)
      expect(shipped.sole.fulfillment_items.map(&:variant)).to eq([variant])
      expect(shipped.sole.cost).to eq(5)
      expect(pending.sole.fulfillment_items.map(&:variant)).to eq([other_variant])
      expect(order.fulfillment_status).to eq('partial')
    end

    it 'fails a partially fulfilled order without line statuses' do
      result = import_order(order: order_values.merge(fulfillment_status: 'partial'))

      expect(result.error.to_s).to include('each line')
    end

    it 'marks a canceled order canceled at its date' do
      canceled_at = Time.zone.parse('2024-03-02 09:00')
      order = imported_order(order: order_values.merge(fulfillment_status: 'unfulfilled', payment_status: 'voided', canceled_at: canceled_at))

      expect(order).to be_canceled
      expect(order.canceled_at).to eq(canceled_at)
    end
  end

  it 'fails an order whose number belongs to another order' do
    create(:order, number: '1001', store: store)

    expect(import_order.error.to_s).to include('1001')
  end

  describe 're-importing' do
    let!(:order) { imported_order(order: order_values.merge(fulfillment_status: 'unfulfilled')) }

    it 'leaves an unchanged order alone' do
      result = import_order(order: order_values.merge(fulfillment_status: 'unfulfilled'))

      expect(result.value).to eq(order: order, outcome: :unchanged)
      expect(Spree::Order.where(number: '1001').count).to eq(1)
    end

    it 'ships a pending fulfillment the newer file says shipped' do
      result = import_order

      expect(result.value[:outcome]).to eq(:refreshed)
      expect(order.reload.fulfillment_status).to eq('fulfilled')
    end

    it 'records the extra refund and the cancellation' do
      import_order(order: order_values.merge(fulfillment_status: 'unfulfilled', payment_status: 'refunded',
                                             refunded_total: BigDecimal('45'), canceled_at: Time.current))

      order.reload
      expect(order.refunds.sum(:amount)).to eq(45)
      expect(order).to be_canceled
      expect(order.payment_status).to eq('voided')
    end

    it 'refreshes again once the snapshot is updated' do
      import_order
      expect(import_order.value[:outcome]).to eq(:unchanged)
    end

    it 'skips an order staff changed in Spree since' do
      order.fulfillments.sole.update_columns(status: 'fulfilled')
      Spree::Orders::UpdateStatuses.call(order: order)

      expect { import_order }.to raise_error(described_class::Skipped, /changed in Spree/)
    end

    it 'does not rewrite lines or money' do
      import_order(order: order_values.merge(total: BigDecimal('999')), items: [lines.first])

      expect(order.reload.line_items.count).to eq(2)
      expect(order.total).to eq(45)
    end
  end
end
