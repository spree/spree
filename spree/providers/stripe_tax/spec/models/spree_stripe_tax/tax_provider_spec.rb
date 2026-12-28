require 'spec_helper'

RSpec.describe SpreeStripeTax::TaxProvider do
  use_record_fixtures

  subject(:provider) { described_class.new }

  let!(:integration) do
    SpreeStripeTax::Integration.create!(
      store: @default_store,
      preferred_restricted_key: 'rk_test_stripe_tax'
    ).tap { |integration| integration.update_column(:active, true) }
  end
  let(:address) do
    Spree::Address.create!(
      first_name: 'John',
      last_name: 'Doe',
      address1: '1 Lovely Street',
      company: 'Company',
      phone: '555-555-0199',
      city: 'Seattle',
      state_code: 'WA',
      country_code: 'US',
      zipcode: '98109'
    )
  end
  let(:cart) { spree_carts(:empty).tap { |cart| cart.update!(ship_address: address, bill_address: address) } }
  let!(:line_item) { Spree::LineItem.create!(variant: spree_variants(:shirt), quantity: 1, cart: cart, order: nil, price: 100) }
  let(:client) { instance_double(SpreeStripeTax::Client) }

  def calculation(reason: 'standard_rated', amount: 825, percentage: '8.25')
    {
      'id' => 'taxcalc_test',
      'line_items' => {
        'data' => [{
          'reference' => line_item.prefixed_id,
          'amount_tax' => amount,
          'tax_behavior' => 'exclusive',
          'tax_breakdown' => [breakdown(reason, amount, percentage, 'Washington', 'state', 'WA')]
        }]
      }
    }
  end

  def breakdown(reason, amount, percentage, name, level, state)
    {
      'amount' => amount,
      'taxability_reason' => reason,
      'jurisdiction' => { 'display_name' => name, 'level' => level, 'country' => 'US', 'state' => state },
      'sourcing' => 'origin',
      'tax_rate_details' => { 'percentage_decimal' => percentage, 'display_name' => name }
    }
  end

  # Answers every line Stripe is sent with one row of the given reason.
  def echo_calculation(reason: 'standard_rated', amount: 100, requests: [])
    allow(client).to receive(:create_calculation) do |body|
      requests << body
      lines = Array(body[:line_items]).map do |line|
        { 'reference' => line[:reference], 'amount_tax' => amount, 'tax_behavior' => line[:tax_behavior],
          'tax_breakdown' => [breakdown(reason, amount, '8.25', 'Washington', 'state', 'WA')] }
      end
      result = { 'id' => 'taxcalc_test', 'line_items' => { 'data' => lines } }
      if body[:shipping_cost]
        result['shipping_cost'] = { 'amount_tax' => amount, 'tax_behavior' => body[:shipping_cost][:tax_behavior],
                                    'tax_breakdown' => [breakdown(reason, amount, '8.25', 'Washington', 'state', 'WA')] }
      end
      result
    end
    requests
  end

  def tax_category(tax_code)
    Spree::TaxCategory.create!(name: tax_code, store: @default_store, tax_code: tax_code)
  end

  def warehouse(name: 'Seattle warehouse', city: 'Seattle', zipcode: '98109', **attributes)
    create_stock_location(
      name: name, store: @default_store, address1: '1600 Pennsylvania Ave NW',
      city: city, zipcode: zipcode, state_code: 'WA', **attributes
    )
  end

  def ship(owner, location:, cost: 100, delivery_method: spree_delivery_methods(:ups))
    Spree::Fulfillment.create!(
      cart: (owner if owner.is_a?(Spree::Cart)),
      order: (owner if owner.is_a?(Spree::Order)),
      stock_location: location,
      cost: cost
    ).tap do |fulfillment|
      fulfillment.add_delivery_method(delivery_method, true)
      owner.line_items.each do |line_item|
        fulfillment.fulfillment_items.create!(
          order_id: fulfillment.order_id, variant_id: line_item.variant_id,
          line_item_id: line_item.id, quantity: line_item.quantity
        )
      end
    end
  end

  def return_shipped_item
    Spree::Return.create!(
      order: spree_orders(:shipped), store: @default_store,
      stock_location: spree_stock_locations(:warehouse),
      return_line_items: [Spree::ReturnLineItem.new(
        fulfillment_item: spree_fulfillment_items(:shipped),
        line_item: spree_line_items(:shipped),
        variant: spree_variants(:shipped_goods), quantity: 1
      )]
    )
  end

  def exchange_shipped_item
    Spree::Exchange.create!(
      order: spree_orders(:shipped), store: @default_store,
      stock_location: spree_stock_locations(:warehouse),
      exchange_line_items: [Spree::ExchangeLineItem.new(
        fulfillment_item: spree_fulfillment_items(:shipped),
        line_item: spree_line_items(:shipped),
        original_variant: spree_variants(:shipped_goods),
        new_variant: spree_variants(:cap), quantity: 1
      )]
    )
  end

  before do
    Rails.cache.clear
    allow(SpreeStripeTax::Integration).to receive(:active_for).with(@default_store).and_return(integration)
    allow(integration).to receive(:client).and_return(client)
    allow(client).to receive(:create_calculation).and_return(calculation)
  end

  it 'writes one row per jurisdiction' do
    provider.estimate(cart)

    row = cart.tax_lines.reload.sole
    expect(row.provider_id).to eq('stripe_tax')
    expect(row.tax_rate_id).to be_nil
    expect(row.amount).to eq(BigDecimal('8.25'))
    expect(row.rate).to eq(BigDecimal('0.0825'))
    expect(row.label).to eq('Washington')
    expect(row.taxability_reason).to eq('standard_rated')
    expect(row.data['stripe_tax']['calculation_id']).to eq('taxcalc_test')
    expect(row.data['stripe_tax']['sourcing']).to eq('origin')
  end

  it 'leaves another provider’s rows alone' do
    foreign = Spree::TaxLine.create!(
      rate: 0.05, label: 'Tax 5%', cart: cart, line_item: line_item, provider_id: 'internal', amount: 3
    )

    provider.estimate(cart)

    expect(foreign.reload.amount).to eq(3)
    expect(cart.tax_lines.where(provider_id: 'stripe_tax').count).to eq(1)
  end

  # Selling a gift card is a prepayment: the tax is due on what the card buys.
  # The card's variant provisions the store's default stock location, which
  # has no street until a merchant fills it in. Quote from a complete one.
  it 'leaves a gift card line out of what Stripe taxes' do
    @default_store.default_stock_location.update!(
      address1: '410 Terry Ave N', city: 'Seattle', zipcode: '98109', state_code: 'WA', country_code: 'US'
    )
    gift_card = spree_products(:cap).tap { |product| product.update!(gift_card: true) }
    gift_card_line = Spree::LineItem.create!(cart: cart, variant: gift_card.default_variant, quantity: 1, price: 50)
    gift_card_line.update_column(:pre_tax_amount, 0)
    requests = echo_calculation

    provider.estimate(cart)

    references = requests.sole[:line_items].pluck(:reference)
    expect(references).to include(line_item.prefixed_id)
    expect(references).not_to include(gift_card_line.prefixed_id)
    expect(cart.tax_lines.reload.pluck(:line_item_id)).to eq([line_item.id])
    expect(gift_card_line.reload.pre_tax_amount).to eq(50)
  end

  it 'sends the discounted amount and does not change Stripe.api_version' do
    previous = Stripe.api_version
    provider.estimate(cart)

    expect(client).to have_received(:create_calculation) do |body|
      line = body[:line_items].sole
      expect(line[:reference]).to eq(line_item.prefixed_id)
      expect(line[:amount]).to eq(Spree::Money::Rounding.to_minor_units(line_item.taxable_basis, cart.currency))
      expect(line[:tax_behavior]).to eq('exclusive')
    end
    expect(Stripe.api_version).to eq(previous)
  end

  it 'writes not_collecting at zero' do
    allow(client).to receive(:create_calculation).and_return(calculation(reason: 'not_collecting', amount: 0, percentage: '0'))

    provider.estimate(cart)

    row = cart.tax_lines.reload.sole
    expect(row.amount).to eq(0)
    expect(row.taxability_reason).to eq('not_collecting')
  end

  it 'refuses not_supported' do
    allow(client).to receive(:create_calculation).and_return(calculation(reason: 'not_supported', amount: 0, percentage: '0'))

    expect { provider.estimate(cart) }.to raise_error(Spree::Tax::CalculationRefused)
    expect(cart.tax_lines.reload).to be_empty
  end

  it 'leaves a tax id Stripe does not know out of the request' do
    identifier = instance_double(Spree::TaxIdentifier, kind: 'not_a_stripe_type', value: 'ABC')

    provider.estimate(cart, tax_identifier: identifier)

    expect(client).to have_received(:create_calculation) do |body|
      expect(body.dig(:customer_details, :tax_ids)).to be_nil
    end
  end

  it 'does not call Stripe when the cart has no tax address' do
    cart.update!(ship_address: nil, bill_address: nil)

    provider.estimate(cart)

    expect(client).not_to have_received(:create_calculation)
    expect(cart.tax_lines.reload).to be_empty
  end

  it 'stops checkout and keeps the previous rows when the integration is disconnected' do
    provider.estimate(cart)
    allow(SpreeStripeTax::Integration).to receive(:active_for).and_return(nil)

    expect { provider.estimate(cart) }.to raise_error(Spree::Tax::ProviderUnavailable)
    expect(client).to have_received(:create_calculation).once
    expect(cart.tax_lines.where(provider_id: 'stripe_tax')).to be_present
  end

  it 'refuses a quote when Stripe leaves out a product it was sent' do
    provider.estimate(cart)
    other = Spree::LineItem.create!(variant: spree_variants(:cap), quantity: 1, cart: cart, order: nil, price: 40)
    allow(client).to receive(:create_calculation).and_return(calculation)

    expect { provider.estimate(cart) }.to raise_error(Spree::Tax::CalculationRefused, /#{other.prefixed_id}/)
    expect(cart.tax_lines.where(provider_id: 'stripe_tax').pluck(:line_item_id)).to eq([line_item.id])
  end

  it 'refuses a quote when Stripe leaves out the shipping it was sent' do
    ship(cart, location: warehouse, cost: 5)

    expect { provider.estimate(cart) }.to raise_error(Spree::Tax::CalculationRefused, /shipping/)
  end

  it 'quotes an admin draft order the way it quotes a cart' do
    order = spree_orders(:empty).tap { |order| order.update!(ship_address: address, bill_address: address) }
    order_line = Spree::LineItem.create!(variant: spree_variants(:cap), quantity: 1, order: order, cart: nil, price: 100)
    requests = echo_calculation

    provider.estimate(order)

    expect(requests.last[:line_items].pluck(:reference)).to include(order_line.prefixed_id)
    expect(order.tax_lines.where(provider_id: 'stripe_tax', line_item_id: order_line.id)).to be_present
  end

  it 'taxes the discounted basis' do
    line_item.update_column(:taxable_adjustment_total, -20)

    provider.estimate(cart)

    expect(client).to have_received(:create_calculation) do |body|
      expect(body[:line_items].sole[:amount]).to eq(Spree::Money::Rounding.to_minor_units(line_item.taxable_basis, cart.currency))
    end
    expect(line_item.taxable_basis).to eq(80)
  end

  it 'prices an inclusive market from the included tax' do
    inclusive = calculation
    inclusive['line_items']['data'].first['tax_behavior'] = 'inclusive'
    allow(client).to receive(:create_calculation).and_return(inclusive)

    provider.estimate(cart, tax_inclusive: true)

    expect(client).to have_received(:create_calculation) do |body|
      expect(body[:line_items].sole[:tax_behavior]).to eq('inclusive')
    end
    expect(line_item.reload.pre_tax_amount).to eq(line_item.taxable_basis - BigDecimal('8.25'))
  end

  it 'drops the tax already calculated when a certificate exempts the line' do
    inclusive = calculation
    inclusive['line_items']['data'].first['tax_behavior'] = 'inclusive'
    exempt = calculation(reason: 'customer_exempt', amount: 0, percentage: '0')
    allow(client).to receive(:create_calculation).and_return(inclusive, exempt)

    provider.estimate(cart, tax_inclusive: true)
    expect(line_item.reload.pre_tax_amount).to eq(line_item.taxable_basis - BigDecimal('8.25'))

    exemption = Spree::TaxExemption.new(reason_code: 'resale', country_code: 'US', state_code: 'WA')
    provider.estimate(cart, tax_inclusive: true, exemptions: [exemption])

    expect(line_item.reload.pre_tax_amount).to eq(line_item.taxable_basis)
    rows = line_item.tax_lines.where(provider_id: 'stripe_tax')
    expect(rows.sole.amount).to eq(0)
    expect(rows.sole.taxability_reason).to eq('customer_exempt')
  end

  it 'sends customer_exempt when a certificate covers the destination' do
    exemption = Spree::TaxExemption.new(reason_code: 'resale', country_code: 'US', state_code: 'WA')

    provider.estimate(cart, exemptions: [exemption])

    expect(client).to have_received(:create_calculation) do |body|
      expect(body.dig(:customer_details, :taxability_override)).to eq('customer_exempt')
    end
  end

  it 'does not exempt a certificate for another country' do
    exemption = Spree::TaxExemption.new(reason_code: 'resale', country_code: 'DE')

    provider.estimate(cart, exemptions: [exemption])

    expect(client).to have_received(:create_calculation) do |body|
      expect(body.dig(:customer_details, :taxability_override)).to be_nil
    end
  end

  it 'does not apply a California exemption to a delivery in Washington' do
    exemption = Spree::TaxExemption.new(reason_code: 'resale', country_code: 'US', state_code: 'CA')

    provider.estimate(cart, exemptions: [exemption])

    expect(client).to have_received(:create_calculation) do |body|
      expect(body[:customer_details]).not_to have_key(:taxability_override)
    end
  end

  it 'quotes an exempt line and a taxable line separately' do
    other = Spree::LineItem.create!(variant: spree_variants(:cap), quantity: 1, cart: cart, order: nil, price: 40)
    exemption = Spree::TaxExemption.new(
      reason_code: 'resale', country_code: 'US', state_code: 'WA',
      item_overrides: [Spree::TaxExemption::ItemOverride.new(item_id: other.prefixed_id, exempt: false)]
    )
    overrides = []
    allow(client).to receive(:create_calculation) do |body|
      overrides << body.dig(:customer_details, :taxability_override)
      {
        'id' => 'taxcalc_test',
        'line_items' => {
          'data' => body[:line_items].map do |line|
            {
              'reference' => line[:reference], 'amount_tax' => 0, 'tax_behavior' => line[:tax_behavior],
              'tax_breakdown' => [breakdown('customer_exempt', 0, '0', 'Washington', 'state', 'WA')]
            }
          end
        }
      }
    end

    provider.estimate(cart, exemptions: [exemption])

    expect(overrides).to contain_exactly('customer_exempt', nil)
  end

  describe 'a line item shipped from two warehouses' do
    let(:san_francisco) { warehouse(name: 'San Francisco warehouse', city: 'San Francisco', zipcode: '94103') }
    let(:seattle) { warehouse }
    let!(:first) { ship(cart, location: san_francisco, cost: 5) }
    let!(:second) { ship(cart, location: seattle, cost: 5) }

    before do
      # A quantity save reprices from the catalog. These examples are about the $100 price.
      line_item.update_columns(quantity: 2)
      [first, second].each { |fulfillment| fulfillment.fulfillment_items.update_all(quantity: 1) }
    end

    it 'refuses an incomplete warehouse before quoting the complete one' do
      seattle.update_column(:zipcode, '')
      echo_calculation

      expect { provider.estimate(cart) }.to raise_error(Spree::Tax::CalculationRefused, /Seattle warehouse has no full address/)
      expect(client).not_to have_received(:create_calculation)
    end

    it 'quotes each warehouse for its own units and its own shipment' do
      requests = echo_calculation

      provider.estimate(cart)

      expect(requests.size).to eq(2)
      by_origin = requests.index_by { |body| body.dig(:ship_from_details, :address, :postal_code) }
      by_origin.each_value do |body|
        expect(body[:line_items].sole).to include(reference: line_item.prefixed_id, amount: 10_000, quantity: 1)
        expect(body[:shipping_cost][:amount]).to eq(500)
        expect(body[:customer_details][:address]).to include(postal_code: '98109')
      end
      expect(by_origin.keys).to contain_exactly('94103', '98109')
    end

    it 'sums the tax from both calculations on the line item' do
      echo_calculation(amount: 100)

      provider.estimate(cart)

      rows = cart.tax_lines.where(provider_id: 'stripe_tax')
      expect(rows.where(line_item_id: line_item.id).sum(:amount)).to eq(BigDecimal('2'))
      expect(rows.where(fulfillment_id: [first.id, second.id]).pluck(:fulfillment_id)).to contain_exactly(first.id, second.id)
    end

    it 'splits the amount by the units each warehouse ships' do
      line_item.update_columns(quantity: 3)
      second.fulfillment_items.update_all(quantity: 2)
      requests = echo_calculation

      provider.estimate(cart)

      lines = requests.to_h { |body| [body.dig(:ship_from_details, :address, :postal_code), body[:line_items].sole] }
      expect(lines['94103']).to include(amount: 10_000, quantity: 1)
      expect(lines['98109']).to include(amount: 20_000, quantity: 2)
    end

    it 'leaves canceled shipments out of the split' do
      second.update_column(:status, 'canceled')
      requests = echo_calculation

      provider.estimate(cart)

      product_lines = requests.flat_map { |body| Array(body[:line_items]) }.select { |line| line[:reference] == line_item.prefixed_id }
      expect(product_lines.sole).to include(amount: 20_000, quantity: 2)
    end

    it 'deducts the included tax from both calculations in an inclusive market' do
      echo_calculation(amount: 100)

      provider.estimate(cart, tax_inclusive: true)

      expect(line_item.reload.pre_tax_amount).to eq(line_item.taxable_basis - BigDecimal('2'))
    end

    it 'keeps the previous rows when the second calculation fails' do
      echo_calculation(amount: 100)
      provider.estimate(cart)
      before = cart.tax_lines.where(provider_id: 'stripe_tax').pluck(:id, :amount)
      calls = 0
      allow(client).to receive(:create_calculation) do |body|
        calls += 1
        raise SpreeStripeTax::RequestError.new('Stripe is down', status: 503) if calls == 2

        { 'id' => 'taxcalc_1', 'line_items' => { 'data' => body[:line_items].map { |line| { 'reference' => line[:reference] } } },
          'shipping_cost' => { 'amount_tax' => 0 } }
      end

      expect { provider.estimate(cart) }.to raise_error(Spree::Tax::ProviderUnavailable)
      expect(cart.tax_lines.where(provider_id: 'stripe_tax').pluck(:id, :amount)).to match_array(before)
    end

    it 'does not quote a shipment whose units were removed' do
      second.fulfillment_items.delete_all
      line_item.update!(quantity: 1)
      requests = echo_calculation

      provider.estimate(cart)

      expect(requests.sole.dig(:ship_from_details, :address, :postal_code)).to eq('94103')
    end
  end

  it 'raises CalculationRefused when Stripe rejects the request' do
    allow(client).to receive(:create_calculation).and_raise(
      SpreeStripeTax::RequestError.new(
        'Invalid postal code', status: 400,
        details: { 'type' => 'Stripe::InvalidRequestError', 'param' => 'customer_details[address][postal_code]' }
      )
    )

    expect { provider.estimate(cart) }.to raise_error(Spree::Tax::CalculationRefused, 'Check the shipping address. Invalid postal code')
    expect(cart.tax_lines.reload).to be_empty
  end

  it 'does not show a rejected tax code to the shopper' do
    allow(client).to receive(:create_calculation).and_raise(
      SpreeStripeTax::RequestError.new(
        'Invalid tax code `txcd_badcode`. See https://stripe.com/docs/tax/tax-categories for the list of available tax codes.',
        status: 400,
        details: { 'type' => 'Stripe::InvalidRequestError', 'param' => 'line_items[0][tax_code]' }
      )
    )

    expect { provider.estimate(cart) }.to raise_error(
      Spree::Tax::CalculationRefused,
      'Tax could not be calculated for this item.'
    )
  end

  it 'raises ProviderUnavailable for a key Stripe rejects, without showing its message as a refusal' do
    allow(Rails.error).to receive(:report)
    allow(client).to receive(:create_calculation).and_raise(
      SpreeStripeTax::RequestError.new(
        'Invalid Stripe API key or insufficient permissions.', status: 401,
        details: { 'type' => 'Stripe::AuthenticationError' }
      )
    )

    expect { provider.estimate(cart) }.to raise_error(Spree::Tax::ProviderUnavailable, 'Invalid Stripe API key or insufficient permissions.')
    expect(Rails.error).to have_received(:report).with(instance_of(SpreeStripeTax::RequestError), hash_including(source: 'spree_stripe_tax'))
  end

  it 'raises ProviderUnavailable for a key without the tax permission' do
    allow(client).to receive(:create_calculation).and_raise(
      SpreeStripeTax::RequestError.new('Not allowed', status: 403, details: { 'type' => 'Stripe::PermissionError' })
    )

    expect { provider.estimate(cart) }.to raise_error(Spree::Tax::ProviderUnavailable)
  end

  it 'raises ProviderUnavailable on a timeout' do
    allow(client).to receive(:create_calculation).and_raise(
      SpreeStripeTax::RequestError.new('Timed out', status: nil, details: { 'type' => 'Stripe::APIConnectionError' })
    )

    expect { provider.estimate(cart) }.to raise_error(Spree::Tax::ProviderUnavailable, 'Timed out')
  end

  it 'raises ProviderUnavailable when Stripe rate limits the call' do
    allow(client).to receive(:create_calculation).and_raise(
      SpreeStripeTax::RequestError.new('Too many requests', status: 429, details: { 'type' => 'Stripe::RateLimitError' })
    )

    expect { provider.estimate(cart) }.to raise_error(Spree::Tax::ProviderUnavailable, 'Too many requests')
  end

  # Credits point at a placed order's sale rows, so only the new line's rows change.
  describe 'adding a line to a placed order' do
    let(:order) { spree_orders(:empty).tap { |order| order.update!(ship_address: address, bill_address: address) } }
    let!(:sold) { Spree::LineItem.create!(variant: spree_variants(:cap), quantity: 1, order: order, cart: nil, price: 100) }
    let!(:added) { Spree::LineItem.create!(variant: spree_variants(:shirt), quantity: 1, order: order, cart: nil, price: 50) }
    let!(:sale_row) do
      Spree::TaxLine.create!(rate: 0.05, label: 'Tax 5%', order: order, line_item: sold, amount: 5, provider_id: 'stripe_tax')
    end

    before { order.update_columns(completed_at: Time.current) }

    it 'quotes only that line and keeps the rows already sold' do
      requests = echo_calculation

      provider.estimate(order, [added])

      expect(requests.sole[:line_items].pluck(:reference)).to eq([added.prefixed_id])
      expect(sale_row.reload.amount).to eq(5)
      expect(added.tax_lines.where(provider_id: 'stripe_tax').count).to eq(1)
    end

    it 'keeps the rows already sold when there is no address to quote' do
      order.update_columns(ship_address_id: nil, bill_address_id: nil)

      provider.estimate(order.reload, [added])

      expect(sale_row.reload.amount).to eq(5)
    end
  end

  it 'does not call Stripe when the order is committed, voided, or refunded' do
    order = spree_orders(:empty)
    provider.commit(order)
    provider.void(order)
    provider.refund(order, [])
    provider.estimate_refund(order, [])

    expect(client).not_to have_received(:create_calculation)
  end

  it 'gives back the recorded tax, and a second refund cannot exceed what is left' do
    return_record = return_shipped_item
    order = return_record.order
    line = return_record.return_line_items.first
    line.line_item.update_columns(quantity: 2)
    Spree::TaxLine.create!(
      rate: 0.05, label: 'Tax 5%', line_item: line.line_item, order: order, amount: 4, provider_id: 'stripe_tax'
    )

    provider.estimate_refund(order, [line])

    expect(line.tax_lines.credits.sole).to have_attributes(amount: 2, provider_id: 'stripe_tax')
    expect(client).not_to have_received(:create_calculation)

    second = return_shipped_item
    other = second.return_line_items.first
    provider.estimate_refund(order, [other])

    credited = Spree::TaxLine.credits.where(original_tax_line_id: line.line_item.tax_lines.charges.ids)
    expect(credited.sum(:amount)).to eq(4)
  end

  describe 'the response cache' do
    # The dummy app runs on :null_store, as test environments should, so the
    # cache needs a real store here to be observable at all.
    before { allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new) }

    it 'answers a repeated estimate without calling Stripe again' do
      provider.estimate(cart)
      provider.estimate(cart)

      expect(client).to have_received(:create_calculation).once
    end

    it 'does not reuse a quote calculated for another day' do
      provider.estimate(cart, tax_date: Time.utc(2026, 6, 15, 12))
      provider.estimate(cart, tax_date: Time.utc(2026, 6, 13, 12))

      expect(client).to have_received(:create_calculation).twice
    end

    it 'reuses the quote when a shipment is replaced by one with the same cost' do
      echo_calculation
      location = warehouse
      ship(cart, location: location, cost: 5)

      provider.estimate(cart)
      cart.fulfillments.destroy_all
      ship(cart, location: location, cost: 5)
      provider.estimate(cart)

      expect(client).to have_received(:create_calculation).once

      cart.fulfillments.destroy_all
      ship(cart, location: location, cost: 9)
      provider.estimate(cart)

      expect(client).to have_received(:create_calculation).twice
    end

    it 'quotes again when an exemption starts covering the cart' do
      provider.estimate(cart)
      exemption = Spree::TaxExemption.new(reason_code: 'resale', country_code: 'US', state_code: 'WA')

      provider.estimate(cart, exemptions: [exemption])

      expect(client).to have_received(:create_calculation).twice
    end

    it 'quotes again when the tax code changes' do
      provider.estimate(cart)
      category = line_item.tax_category || tax_category('txcd_99999999')
      category.update!(tax_code: 'txcd_99999999')
      line_item.update!(tax_category: category)

      provider.estimate(cart)

      expect(client).to have_received(:create_calculation).twice
    end

    it 'restores the normal tax once an exemption is removed' do
      exemption = Spree::TaxExemption.new(reason_code: 'resale', country_code: 'US', state_code: 'WA')
      allow(client).to receive(:create_calculation) do |body|
        exempt = body.dig(:customer_details, :taxability_override).present?
        calculation(reason: exempt ? 'customer_exempt' : 'standard_rated', amount: exempt ? 0 : 825)
      end

      provider.estimate(cart, exemptions: [exemption])
      provider.estimate(cart)

      expect(cart.tax_lines.where(provider_id: 'stripe_tax').sole.amount).to eq(BigDecimal('8.25'))
      expect(client).to have_received(:create_calculation).twice
    end
  end

  it 'searches Stripe tax codes from its own cache' do
    # The dummy app runs on :null_store, so this example needs a store that keeps the list.
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
    allow(client).to receive(:list_tax_codes).and_return([
      { 'id' => 'txcd_99999999', 'name' => 'General - Tangible Goods', 'description' => 'Physical goods' },
      { 'id' => 'txcd_30011000', 'name' => 'Clothing', 'description' => 'Apparel' }
    ])

    expect(described_class.tax_codes(@default_store, query: 'cloth')).to eq([{ code: 'txcd_30011000', description: 'Clothing' }])
    expect(described_class.tax_codes(@default_store, query: '  apparel ')).to eq([{ code: 'txcd_30011000', description: 'Clothing' }])
    described_class.tax_codes(@default_store, query: 'tangible')

    expect(client).to have_received(:list_tax_codes).once
    expect(described_class.tax_code_lookup?).to be(true)
  end

  it 'is not selectable until an integration is connected' do
    allow(SpreeStripeTax::Integration).to receive(:active_for).and_call_original

    expect(described_class.available_for_store?(@default_store)).to be(true)

    integration.update!(active: false)
    expect(described_class.available_for_store?(@default_store)).to be(false)
  end

  describe 'shipping' do
    let(:location) { warehouse }

    it 'splits the shipping tax across the fulfillments that share an origin' do
      line_item.update!(quantity: 2)
      first = ship(cart, location: location, cost: 30)
      second = ship(cart, location: location, cost: 10)
      first.fulfillment_items.update_all(quantity: 1)
      second.fulfillment_items.update_all(quantity: 1)
      requests = echo_calculation(amount: 400)

      provider.estimate(cart)

      expect(requests.sole[:line_items].sole).to include(reference: line_item.prefixed_id, quantity: 2)
      expect(requests.sole[:shipping_cost][:amount]).to eq(4000)
      shipping_rows = cart.tax_lines.where(provider_id: 'stripe_tax').where.not(fulfillment_id: nil)
      expect(shipping_rows.to_h { |row| [row.fulfillment_id, row.amount] }).to eq(first.id => BigDecimal('3'), second.id => BigDecimal('1'))
    end

    it 'gives zero-basis shipping tax to the first fulfillment and does not add any' do
      first = ship(cart, location: location, cost: 0)
      second = ship(cart, location: location, cost: 0)
      body = {
        'id' => 'taxcalc_ship',
        'shipping_cost' => {
          'amount_tax' => 100,
          'tax_behavior' => 'exclusive',
          'tax_breakdown' => [breakdown('standard_rated', 100, '8.25', 'Washington', 'state', 'WA')]
        }
      }
      row = SpreeStripeTax::CalculationLine.from_response(body, currency: cart.currency).sole

      provider.send(:write_shipping, cart, [first, second], [row])

      amounts = cart.tax_lines.where(provider_id: 'stripe_tax').to_h { |tax_line| [tax_line.fulfillment_id, tax_line.amount] }
      expect(amounts).to eq(first.id => BigDecimal('1'), second.id => 0)
      expect(amounts.values.sum).to eq(BigDecimal('1'))
    end

    it 'quotes shipments under different shipping tax codes as separate calculations' do
      freight = tax_category('txcd_92010001')
      ground = tax_category('txcd_20030000')
      # update! reprices the line from the catalog. The $100 price has to stay.
      line_item.update_columns(quantity: 2)
      first = ship(cart, location: location, cost: 5, delivery_method: create_delivery_method(name: 'Freight', store: @default_store))
      second = ship(cart, location: location, cost: 7, delivery_method: create_delivery_method(name: 'Ground', store: @default_store))
      first.fulfillment_items.update_all(quantity: 1)
      second.fulfillment_items.update_all(quantity: 1)
      first.delivery_method.update!(tax_category: freight)
      second.delivery_method.update!(tax_category: ground)
      requests = echo_calculation

      provider.estimate(cart)

      by_code = requests.index_by { |body| body.dig(:shipping_cost, :tax_code) }
      expect(by_code.keys).to contain_exactly('txcd_92010001', 'txcd_20030000')
      expect(by_code['txcd_92010001'][:line_items].sole).to include(reference: line_item.prefixed_id, quantity: 1, amount: 10_000)
      expect(by_code['txcd_92010001'][:shipping_cost][:amount]).to eq(500)
      expect(by_code['txcd_20030000'][:line_items].sole).to include(reference: line_item.prefixed_id, quantity: 1, amount: 10_000)
      expect(by_code['txcd_20030000'][:shipping_cost][:amount]).to eq(700)
      expect(requests.sum { |body| body[:line_items].sum { |line| line[:amount] } }).to eq(20_000)
    end

    it 'sends a free product with its shipping charge' do
      line_item.update!(price: 0)
      ship(cart, location: location, cost: 5)
      requests = echo_calculation

      provider.estimate(cart)

      expect(requests.sole[:line_items].sole).to include(reference: line_item.prefixed_id, amount: 0, quantity: 1)
      expect(requests.sole[:shipping_cost]).to include(amount: 500)
    end

    it 'omits the shipping tax code when the method has none' do
      ship(cart, location: location, cost: 5)
      requests = echo_calculation

      provider.estimate(cart)

      expect(requests.sole[:shipping_cost]).not_to have_key(:tax_code)
    end

    it 'quotes a shipment with no shipping tax code apart from one with a code' do
      freight = tax_category('txcd_92010001')
      line_item.update_columns(quantity: 2)
      first = ship(cart, location: location, delivery_method: create_delivery_method(name: 'Freight', store: @default_store))
      second = ship(cart, location: location)
      first.fulfillment_items.update_all(quantity: 1)
      second.fulfillment_items.update_all(quantity: 1)
      first.delivery_method.update!(tax_category: freight)
      requests = echo_calculation

      provider.estimate(cart)

      expect(requests.map { |body| body[:shipping_cost][:tax_code] }).to contain_exactly(nil, 'txcd_92010001')
    end

    it 'quotes a fee from the warehouse of its own shipment' do
      first_location = warehouse(name: 'San Francisco warehouse', city: 'San Francisco', zipcode: '94103')
      line_item.update_columns(quantity: 2)
      first = ship(cart, location: first_location)
      second = ship(cart, location: location)
      first.fulfillment_items.update_all(quantity: 1)
      second.fulfillment_items.update_all(quantity: 1)
      fee = Spree::Fee.create!(label: 'Handling fee', kind: 'handling', cart: cart, order: nil, fulfillment: second, amount: 3)
      requests = echo_calculation

      provider.estimate(cart)

      from_fee = requests.find { |body| body[:line_items].any? { |line| line[:reference] == fee.prefixed_id } }
      expect(from_fee.dig(:ship_from_details, :address, :postal_code)).to eq('98109')
    end

    it 'records an exempt shipment locally and quotes the taxable product without it' do
      fulfillment = ship(cart, location: location, cost: 5)
      exemption = Spree::TaxExemption.new(
        reason_code: 'resale', country_code: 'US', state_code: 'WA',
        item_overrides: [Spree::TaxExemption::ItemOverride.new(item_id: line_item.prefixed_id, exempt: false)]
      )
      requests = echo_calculation

      provider.estimate(cart, exemptions: [exemption])

      expect(requests.sole[:line_items].sole).to include(reference: line_item.prefixed_id)
      expect(requests.sole).not_to have_key(:shipping_cost)
      expect(requests.sole.dig(:customer_details, :taxability_override)).to be_nil
      row = cart.tax_lines.find_by!(provider_id: 'stripe_tax', fulfillment_id: fulfillment.id)
      expect(row.amount).to eq(0)
      expect(row.taxability_reason).to eq('customer_exempt')
    end

    it 'quotes a line whose only shipment was canceled from the store default' do
      @default_store.stock_locations.update_all(default: false)
      warehouse(name: 'Main warehouse', city: 'Washington', zipcode: '20500', default: true)
      canceled = ship(cart, location: location)
      canceled.update_column(:status, 'canceled')
      requests = echo_calculation

      provider.estimate(cart)

      expect(requests.sole.dig(:ship_from_details, :address, :postal_code)).to eq('20500')
    end

    it 'refuses shipping beside only a gift card' do
      gift_card = spree_products(:cap).tap { |product| product.update!(gift_card: true, tax_category: tax_category('txcd_10502000')) }
      line_item.update!(variant: gift_card.default_variant)
      ship(cart, location: location, cost: 5)

      expect { provider.estimate(cart) }.to raise_error(
        Spree::Tax::CalculationRefused, 'Tax could not be calculated for the shipping on this order.'
      )
      expect(client).not_to have_received(:create_calculation)
    end

    it 'refuses a taxable shipment when the certificate exempts only its products' do
      fulfillment = ship(cart, location: location, cost: 5)
      exemption = Spree::TaxExemption.new(
        reason_code: 'resale', country_code: 'US', state_code: 'WA',
        item_overrides: [Spree::TaxExemption::ItemOverride.new(item_id: fulfillment.prefixed_id, exempt: false)]
      )
      echo_calculation

      expect { provider.estimate(cart, exemptions: [exemption]) }.to raise_error(Spree::Tax::CalculationRefused)
    end

    it 'does not refuse a free shipment beside only a gift card' do
      gift_card = spree_products(:cap).tap { |product| product.update!(gift_card: true) }
      line_item.update!(variant: gift_card.default_variant)
      ship(cart, location: location, cost: 0)

      expect { provider.estimate(cart) }.not_to raise_error
      expect(client).not_to have_received(:create_calculation)
    end
  end

  it 'clears the shipping tax when shipping becomes free and restores it when the charge returns' do
    fulfillment = ship(cart, location: warehouse, cost: 5)
    allow(client).to receive(:create_calculation) do |body|
      shipping_tax = body[:shipping_cost][:amount] / 10
      {
        'id' => 'taxcalc_test',
        'line_items' => { 'data' => body[:line_items].map { |line| { 'reference' => line[:reference], 'amount_tax' => 0 } } },
        'shipping_cost' => { 'amount_tax' => shipping_tax, 'tax_behavior' => 'exclusive',
                             'tax_breakdown' => [breakdown('standard_rated', shipping_tax, '10', 'Washington', 'state', 'WA')] }
      }
    end
    shipping_tax = -> { cart.tax_lines.where(provider_id: 'stripe_tax', fulfillment_id: fulfillment.id).sum(:amount) }

    provider.estimate(cart)
    expect(shipping_tax.call).to eq(BigDecimal('0.5'))

    fulfillment.update_column(:cost, 0)
    provider.estimate(cart)
    expect(shipping_tax.call).to eq(0)

    fulfillment.update_column(:cost, 5)
    provider.estimate(cart)
    expect(shipping_tax.call).to eq(BigDecimal('0.5'))
  end

  it 'refuses a location with more products than Stripe takes rather than splitting its shipping' do
    stub_const('SpreeStripeTax::TaxProvider::MAX_LINE_ITEMS', 1)
    Spree::LineItem.create!(variant: spree_variants(:cap), quantity: 1, cart: cart, order: nil, price: 40)
    ship(cart, location: warehouse, cost: 5)
    requests = echo_calculation

    expect { provider.estimate(cart) }.to raise_error(Spree::Tax::CalculationRefused, /more than 1 products/)
    expect(requests).to be_empty
  end

  describe 'what is left out of the request' do
    it 'refuses a warehouse whose address is incomplete' do
      incomplete = warehouse(name: 'No postal code', zipcode: '')
      ship(cart, location: incomplete)

      expect { provider.estimate(cart) }.to raise_error(
        Spree::Tax::CalculationRefused,
        'No postal code has no full address, so Stripe Tax cannot quote orders shipped from it'
      )
    end

    it 'sends a free item at amount zero' do
      free = Spree::LineItem.create!(variant: spree_variants(:cap), quantity: 1, cart: cart, order: nil, price: 0)
      requests = echo_calculation

      provider.estimate(cart)

      lines = requests.flat_map { |body| Array(body[:line_items]) }
      expect(lines).to include(include(reference: line_item.prefixed_id))
      expect(lines).to include(include(reference: free.prefixed_id, amount: 0))
    end

    it 'sends free shipping as shipping_cost' do
      ship(cart, location: warehouse, cost: 0)
      requests = echo_calculation

      provider.estimate(cart)

      expect(requests.sole[:shipping_cost]).to include(amount: 0)
      expect(requests.sole[:line_items].pluck(:reference)).to eq([line_item.prefixed_id])
    end

    it 'does not call Stripe when the group amounts are all zero, and clears its old rows' do
      provider.estimate(cart)
      line_item.update!(price: 0)
      ship(cart, location: warehouse, cost: 0)

      provider.estimate(cart.reload)

      expect(client).to have_received(:create_calculation).once
      expect(cart.tax_lines.where(provider_id: 'stripe_tax')).to be_empty
    end
  end

  describe '#estimate_replacement' do
    let(:exchange) { exchange_shipped_item }
    let(:order) { exchange.order }
    let(:line) { exchange.exchange_line_items.first }

    before do
      allow(SpreeStripeTax::Integration).to receive(:active_for).with(order.store).and_return(integration)
    end

    it 'quotes the quantity being sent and writes rows on the exchange line' do
      requests = echo_calculation(amount: 250)

      provider.estimate_replacement(order, [line])

      expect(requests.sole[:line_items].sole).to include(reference: line.prefixed_id, quantity: line.credited_quantity)
      expect(line.tax_lines.charges.where(provider_id: 'stripe_tax').sole.amount).to eq(BigDecimal('2.5'))
    end

    it 'replaces an earlier engine’s charges and leaves the credit and the sale' do
      earlier = Spree::TaxLine.create!(
        rate: 0.05, label: 'Tax 5%', order: order, line_item: nil, exchange_line_item: line, amount: 4, provider_id: 'internal'
      )
      credit = Spree::TaxLine.create!(
        rate: 0.05, label: 'Tax 5%', order: order, line_item: nil, exchange_line_item: line, credit: true, amount: 1, provider_id: 'internal'
      )
      sale = Spree::TaxLine.create!(
        rate: 0.05, label: 'Tax 5%', line_item: line.line_item, order: order, amount: 3, provider_id: 'internal'
      )
      echo_calculation(amount: 250)

      provider.estimate_replacement(order, [line])

      expect { earlier.reload }.to raise_error(ActiveRecord::RecordNotFound)
      expect(line.tax_lines.charges.where(provider_id: 'stripe_tax').sole.amount).to eq(BigDecimal('2.5'))
      expect(line.tax_lines.credits).to eq([credit])
      expect(sale.reload.amount).to eq(3)
    end

    it 'does not rewrite the original order when quoting a replacement' do
      belt = spree_products(:belt).tap { |product| product.update!(gift_card: true) }
      gift = Spree::LineItem.create!(
        order: order, cart: nil, variant: belt.default_variant, quantity: 1, price: 100, skip_tax_estimation: true
      )
      gift.update_column(:pre_tax_amount, 1)
      original = order.line_items.where.not(id: gift.id).first
      original.update_column(:pre_tax_amount, BigDecimal('7.77'))
      echo_calculation

      provider.estimate_replacement(order, [line])

      expect(gift.reload.pre_tax_amount).to eq(1)
      expect(original.reload.pre_tax_amount).to eq(BigDecimal('7.77'))
    end

    it 'does not rewrite the original order when a replacement has no tax address' do
      belt = spree_products(:belt).tap { |product| product.update!(gift_card: true) }
      gift = Spree::LineItem.create!(
        order: order, cart: nil, variant: belt.default_variant, quantity: 1, price: 100, skip_tax_estimation: true
      )
      gift.update_column(:pre_tax_amount, 1)
      allow(order).to receive(:tax_address).and_return(nil)

      provider.estimate_replacement(order, [line])

      expect(gift.reload.pre_tax_amount).to eq(1)
      expect(client).not_to have_received(:create_calculation)
    end

    it 'does not quote a gift card replacement and drops an earlier charge' do
      belt = spree_products(:belt).tap { |product| product.update!(gift_card: true) }
      line.update!(new_variant: belt.default_variant)
      earlier = Spree::TaxLine.create!(
        rate: 0.05, label: 'Tax 5%', order: order, line_item: nil, exchange_line_item: line, amount: 4, provider_id: 'stripe_tax'
      )

      provider.estimate_replacement(order, [line])

      expect(client).not_to have_received(:create_calculation)
      expect { earlier.reload }.to raise_error(ActiveRecord::RecordNotFound)
    end

    it 'sweeps its rows and does not call Stripe once nothing is being sent' do
      echo_calculation
      provider.estimate_replacement(order, [line])
      exchange.update!(status: 'canceled')

      provider.estimate_replacement(order, [line.reload])

      expect(line.tax_lines.reload).to be_empty
      expect(client).to have_received(:create_calculation).once
    end
  end

  describe '.setup_issues' do
    let(:store) { spree_stores(:other) }

    def location(**attributes)
      Spree::StockLocation.create!(
        {
          address1: '1600 Pennsylvania Ave NW',
          city: 'Washington',
          zipcode: '20500',
          country_code: 'US',
          state_code: 'AL',
          store: store
        }.merge(attributes)
      )
    end

    it 'finds nothing when every location has a full address' do
      location(name: 'Main warehouse')

      expect(described_class.setup_issues(store)).to eq([])
    end

    it 'names a location without a full address' do
      location(name: 'No street', address1: '')

      issue = described_class.setup_issues(store).sole
      expect(issue[:key]).to eq('origin_address_incomplete')
      expect(issue[:label]).to start_with('No street has no full address')
    end

    it 'names a seller location without a full address' do
      location(name: 'Main warehouse')
      location(name: 'Seller depot', seller: spree_sellers(:newcomer), zipcode: '')

      expect(described_class.setup_issues(store).sole[:label]).to start_with('Seller depot has no full address')
    end

    it 'reports a store with no location of its own' do
      expect(described_class.setup_issues(store).sole[:key]).to eq('origin_missing')
    end
  end
end
