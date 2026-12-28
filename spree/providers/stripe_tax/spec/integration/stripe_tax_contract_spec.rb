require 'spec_helper'

# What Stripe Tax actually returns, played back from cassettes. A missing
# cassette fails the example. Recording: see the README. Never hand-author one.
#
# There is no filing here. Commit, void and refund do not call Stripe.
RSpec.describe 'Stripe Tax API contract', :vcr do
  use_record_fixtures

  # The response echoes the reference we sent. VCR matches the method and the
  # URL, not the body, so the recorded id has to be the id the example creates.
  RECORDED_LINE_ITEM_ID = 1
  SECOND_RECORDED_LINE_ITEM_ID = 2
  RECORDED_FULFILLMENT_ID = 1
  SECOND_RECORDED_FULFILLMENT_ID = 2

  let(:api_key) { ENV.fetch('STRIPE_TAX_API_KEY', 'rk_test_recorded') }
  let(:integration) do
    SpreeStripeTax::Integration.new(store: @default_store, preferred_restricted_key: api_key)
  end
  let(:provider) { SpreeStripeTax::TaxProvider.new }

  def seattle_address(**attributes)
    Spree::Address.create!(
      {
        first_name: 'John',
        last_name: 'Doe',
        address1: '1 Lovely Street',
        company: 'Company',
        phone: '555-555-0199',
        city: 'Seattle',
        state_code: 'WA',
        country_code: 'US',
        zipcode: '98109'
      }.merge(attributes)
    )
  end

  def origin
    create_stock_location(
      name: 'Irvine', store: @default_store, default: true, state_code: 'CA',
      city: 'Irvine', zipcode: '92614', address1: '2000 Main Street'
    )
  end

  def warehouse(name:, city:, state_code:, zipcode:, address1:)
    create_stock_location(
      name: name, store: @default_store, city: city, state_code: state_code,
      zipcode: zipcode, address1: address1
    )
  end

  def recorded_line_item(cart, **attributes)
    Spree::LineItem.create!(
      { id: RECORDED_LINE_ITEM_ID, cart: cart, order: nil, variant: spree_variants(:shirt), quantity: 1, price: 100 }.merge(attributes)
    )
  end

  def ship(cart, location:, cost:, id:)
    Spree::Fulfillment.create!(id: id, cart: cart, stock_location: location, cost: cost).tap do |fulfillment|
      fulfillment.add_delivery_method(spree_delivery_methods(:ups), true)
      cart.line_items.each do |line_item|
        fulfillment.fulfillment_items.create!(
          variant_id: line_item.variant_id, line_item_id: line_item.id, quantity: line_item.quantity
        )
      end
    end
  end

  def seattle_cart(price: 100)
    cart = spree_carts(:empty).tap { |cart| cart.update!(ship_address: seattle_address, bill_address: seattle_address) }
    recorded_line_item(cart, price: price)
    ship(cart, location: origin, cost: 10, id: RECORDED_FULFILLMENT_ID)
    cart.reload
  end

  def cart_for(city:, state_code:, zipcode:)
    address = seattle_address(city: city, state_code: state_code, zipcode: zipcode)
    spree_carts(:empty).tap { |cart| cart.update!(ship_address: address, bill_address: address) }
  end

  # The client is built per call. One instance is what the example asserts on,
  # and what VCR records. A cassette matches the method and URL, never the body.
  def with_recorded_requests
    allow(SpreeStripeTax::Integration).to receive(:active_for).and_return(integration)
    client = integration.client
    allow(integration).to receive(:client).and_return(client)
    sent = []
    allow(client).to receive(:create_calculation).and_wrap_original do |original, body|
      sent << body
      original.call(body)
    end
    yield sent
  end

  def tax_snapshot(owner)
    owner.tax_lines.reload.where(provider_id: 'stripe_tax').sort_by { |row|
      [row.line_item_id.to_i, row.fulfillment_id.to_i, row.label.to_s, row.taxability_reason.to_s, row.amount]
    }.map { |row|
      item = row.line_item_id ? "line #{row.line_item_id}" : "shipment #{row.fulfillment_id}"
      "#{item} #{row.label} #{format('%.2f', row.amount)} #{row.taxability_reason} included=#{row.included}"
    }
  end

  describe 'ping' do
    it 'reports a key that can read registrations', vcr: { cassette_name: 'ping/authenticated' } do
      connected = SpreeStripeTax::Integration.new(store: @default_store, preferred_restricted_key: api_key)

      expect(connected.can_connect?).to be(true)
      expect(connected.connection_error_message).to be_nil
    end

    it 'reports a rejected key without quoting it', vcr: { cassette_name: 'ping/unauthorized' } do
      rejected = SpreeStripeTax::Integration.new(store: @default_store, preferred_restricted_key: 'rk_test_deliberately_wrong')

      expect(rejected.can_connect?).to be(false)
      expect(rejected.connection_error_message).to eq('Invalid Stripe API key or insufficient permissions.')
      expect(rejected.connection_error_message).not_to include('rk_test')
    end
  end

  describe 'tax codes' do
    before do
      Rails.cache.clear
      allow(SpreeStripeTax::Integration).to receive(:active_for).and_return(integration)
    end

    it 'finds a clothing code by its name', vcr: { cassette_name: 'tax_codes/clothing' } do
      codes = SpreeStripeTax::TaxProvider.tax_codes(@default_store, query: 'clothing')

      expect(codes).not_to be_empty
      expect(codes).to all(include(code: a_string_starting_with('txcd_'), description: be_present))
      expect(codes.map { |code| code[:description] }).to include(a_string_matching(/cloth/i))
    end
  end

  describe 'estimate' do
    before { allow(SpreeStripeTax::Integration).to receive(:active_for).and_return(integration) }

    it 'prices a product and the shipping beside it', vcr: { cassette_name: 'estimate/us_with_shipping' } do
      cart = seattle_cart
      provider.estimate(cart)

      rows = cart.tax_lines.reload.where(provider_id: 'stripe_tax')
      expect(rows.map(&:taxability_reason)).to all(be_in(Spree::TaxLine.taxability_reasons))
      expect(rows.map(&:country_code)).to all(eq('US'))
      expect(rows.select { |row| row.line_item_id == RECORDED_LINE_ITEM_ID }).not_to be_empty
      expect(rows.select { |row| row.fulfillment_id == RECORDED_FULFILLMENT_ID }).not_to be_empty
    end

    it 'does not call Stripe for a shipment with no product beside it' do
      cart = seattle_cart
      cart.line_items.destroy_all

      expect(integration).not_to receive(:client)
      provider.estimate(cart)

      expect(cart.tax_lines.reload.where(provider_id: 'stripe_tax')).to be_empty
    end

    it 'records a customer exemption Stripe applied', vcr: { cassette_name: 'estimate/customer_exempt' } do
      cart = seattle_cart
      exemption = Spree::TaxExemption.new(reason_code: 'resale', country_code: 'US', state_code: 'WA')
      provider.estimate(cart, exemptions: [exemption])

      rows = cart.tax_lines.reload.where(provider_id: 'stripe_tax')
      expect(rows).not_to be_empty
      expect(rows.map(&:taxability_reason)).to all(eq('customer_exempt'))
      expect(rows.sum(&:amount)).to eq(0)
    end

    # Two products, two warehouses. One line split across warehouses is the
    # example below this, and a single origin is the cassette above.
    it 'quotes each origin separately', vcr: { cassette_name: 'estimate/multiple_origins' } do
      irvine = origin
      austin = warehouse(name: 'Austin', city: 'Austin', state_code: 'TX', zipcode: '78701', address1: '100 Congress Ave')
      cart = cart_for(city: 'Seattle', state_code: 'WA', zipcode: '98109')
      first = recorded_line_item(cart, price: 100)
      ship(cart, location: irvine, cost: 10, id: RECORDED_FULFILLMENT_ID)
      second = recorded_line_item(cart, variant: spree_variants(:cap), id: SECOND_RECORDED_LINE_ITEM_ID, price: 40)
      austin_shipment = ship(cart, location: austin, cost: 8, id: SECOND_RECORDED_FULFILLMENT_ID)
      austin_shipment.fulfillment_items.where.not(line_item_id: second.id).delete_all

      sent = []
      with_recorded_requests do |requests|
        provider.estimate(cart.reload)
        sent = requests
      end

      by_origin = sent.index_by { |body| body.dig(:ship_from_details, :address, :postal_code) }
      expect(by_origin.keys).to contain_exactly('92614', '78701')
      expect(by_origin['92614'][:line_items].sole).to include(reference: first.prefixed_id, amount: 10_000, quantity: 1, tax_behavior: 'exclusive')
      expect(by_origin['92614'][:shipping_cost]).to include(amount: 1_000, tax_behavior: 'exclusive')
      expect(by_origin['78701'][:line_items].sole).to include(reference: second.prefixed_id, amount: 4_000, quantity: 1, tax_behavior: 'exclusive')
      expect(by_origin['78701'][:shipping_cost]).to include(amount: 800, tax_behavior: 'exclusive')
      expect(sent).to all(include(currency: 'usd'))
      expect(sent.map { |body| body.dig(:customer_details, :address, :postal_code) }).to all(eq('98109'))
      expect(cart.tax_lines.where(line_item_id: first.id).sum(:amount)).to eq('10.55'.to_d)
      expect(cart.tax_lines.where(fulfillment_id: RECORDED_FULFILLMENT_ID).sum(:amount)).to eq('1.06'.to_d)
      expect(cart.tax_lines.where(line_item_id: second.id).sum(:amount)).to eq('4.22'.to_d)
      expect(cart.tax_lines.where(fulfillment_id: SECOND_RECORDED_FULFILLMENT_ID).sum(:amount)).to eq('0.84'.to_d)
      expect(tax_snapshot(cart)).to eq([
        'shipment 1 King 0.24 standard_rated included=false',
        'shipment 1 King County Regional Transit Authority 0.14 standard_rated included=false',
        'shipment 1 Seattle 0.03 standard_rated included=false',
        'shipment 1 Washington 0.65 standard_rated included=false',
        'shipment 2 King 0.19 standard_rated included=false',
        'shipment 2 King County Regional Transit Authority 0.11 standard_rated included=false',
        'shipment 2 Seattle 0.02 standard_rated included=false',
        'shipment 2 Washington 0.52 standard_rated included=false',
        'line 1 King 2.40 standard_rated included=false',
        'line 1 King County Regional Transit Authority 1.40 standard_rated included=false',
        'line 1 Seattle 0.25 standard_rated included=false',
        'line 1 Washington 6.50 standard_rated included=false',
        'line 2 King 0.96 standard_rated included=false',
        'line 2 King County Regional Transit Authority 0.56 standard_rated included=false',
        'line 2 Seattle 0.10 standard_rated included=false',
        'line 2 Washington 2.60 standard_rated included=false'
      ])
    end

    # The product is free and still sent. Shipping beside it can still be taxable.
    it 'taxes shipping beside a zero-value product', vcr: { cassette_name: 'estimate/zero_value_product' } do
      cart = seattle_cart(price: 0)
      line = cart.line_items.find(RECORDED_LINE_ITEM_ID)
      shipment = cart.fulfillments.find(RECORDED_FULFILLMENT_ID)

      sent = []
      with_recorded_requests do |requests|
        provider.estimate(cart)
        sent = requests
      end

      body = sent.sole
      expect(body[:line_items].sole).to include(reference: line.prefixed_id, amount: 0, quantity: 1, tax_behavior: 'exclusive')
      expect(body[:shipping_cost]).to include(amount: 1_000, tax_behavior: 'exclusive')
      expect(body.dig(:ship_from_details, :address, :postal_code)).to eq('92614')
      expect(body.dig(:customer_details, :address, :postal_code)).to eq('98109')
      expect(cart.tax_lines.where(line_item_id: line.id).sum(:amount)).to eq(0)
      expect(cart.tax_lines.where(fulfillment_id: shipment.id).sum(:amount)).to eq('1.06'.to_d)
      expect(tax_snapshot(cart)).to eq([
        'shipment 1 King 0.24 standard_rated included=false',
        'shipment 1 King County Regional Transit Authority 0.14 standard_rated included=false',
        'shipment 1 Seattle 0.03 standard_rated included=false',
        'shipment 1 Washington 0.65 standard_rated included=false',
        'line 1 King 0.00 standard_rated included=false',
        'line 1 King County Regional Transit Authority 0.00 standard_rated included=false',
        'line 1 Seattle 0.00 standard_rated included=false',
        'line 1 Washington 0.00 standard_rated included=false'
      ])
    end

    # VCR matches the URL, not the body, so a sale that stopped saying it was
    # inclusive would still be replayed this answer. The request is the proof.
    it 'reports the tax already inside a gross price', vcr: { cassette_name: 'estimate/tax_inclusive' } do
      cart = seattle_cart
      line = cart.line_items.find(RECORDED_LINE_ITEM_ID)

      sent = []
      with_recorded_requests do |requests|
        provider.estimate(cart, tax_inclusive: true)
        sent = requests
      end

      body = sent.sole
      expect(body[:line_items].sole).to include(reference: line.prefixed_id, amount: 10_000, quantity: 1, tax_behavior: 'inclusive')
      expect(body[:shipping_cost]).to include(amount: 1_000, tax_behavior: 'inclusive')
      shipment = cart.fulfillments.find(RECORDED_FULFILLMENT_ID)
      expect(cart.tax_lines.where(line_item_id: line.id).sum(:amount)).to eq('9.55'.to_d)
      expect(cart.tax_lines.where(fulfillment_id: shipment.id).sum(:amount)).to eq('0.95'.to_d)
      expect(line.reload.pre_tax_amount).to eq('90.45'.to_d)
      expect(tax_snapshot(cart)).to eq([
        'shipment 1 King 0.22 standard_rated included=true',
        'shipment 1 King County Regional Transit Authority 0.13 standard_rated included=true',
        'shipment 1 Seattle 0.02 standard_rated included=true',
        'shipment 1 Washington 0.58 standard_rated included=true',
        'line 1 King 2.17 standard_rated included=true',
        'line 1 King County Regional Transit Authority 1.27 standard_rated included=true',
        'line 1 Seattle 0.23 standard_rated included=true',
        'line 1 Washington 5.88 standard_rated included=true'
      ])
    end

    it 'splits one line across two warehouses', vcr: { cassette_name: 'estimate/split_fulfillment' } do
      irvine = origin
      seattle = warehouse(name: 'Seattle', city: 'Seattle', state_code: 'WA', zipcode: '98109', address1: '400 Broad St')
      cart = cart_for(city: 'Seattle', state_code: 'WA', zipcode: '98109')
      line = recorded_line_item(cart, price: 100)
      line.update_columns(quantity: 2)
      first = ship(cart, location: irvine, cost: 5, id: RECORDED_FULFILLMENT_ID)
      second = ship(cart, location: seattle, cost: 5, id: SECOND_RECORDED_FULFILLMENT_ID)
      first.fulfillment_items.update_all(quantity: 1)
      second.fulfillment_items.update_all(quantity: 1)

      sent = []
      with_recorded_requests do |requests|
        provider.estimate(cart.reload)
        sent = requests
      end

      by_origin = sent.index_by { |body| body.dig(:ship_from_details, :address, :postal_code) }
      expect(by_origin.keys).to contain_exactly('92614', '98109')
      by_origin.each_value do |body|
        expect(body[:line_items].sole).to include(reference: line.prefixed_id, amount: 10_000, quantity: 1, tax_behavior: 'exclusive')
        expect(body[:shipping_cost]).to include(amount: 500, tax_behavior: 'exclusive')
        expect(body.dig(:customer_details, :address, :postal_code)).to eq('98109')
      end
      expect(cart.tax_lines.where(line_item_id: line.id).sum(:amount)).to eq('21.10'.to_d)
      expect(cart.tax_lines.where(fulfillment_id: first.id).sum(:amount)).to eq('0.53'.to_d)
      expect(cart.tax_lines.where(fulfillment_id: second.id).sum(:amount)).to eq('0.53'.to_d)
      expect(tax_snapshot(cart)).to eq([
        'shipment 1 King 0.12 standard_rated included=false',
        'shipment 1 King County Regional Transit Authority 0.07 standard_rated included=false',
        'shipment 1 Seattle 0.01 standard_rated included=false',
        'shipment 1 Washington 0.33 standard_rated included=false',
        'shipment 2 King 0.12 standard_rated included=false',
        'shipment 2 King County Regional Transit Authority 0.07 standard_rated included=false',
        'shipment 2 Seattle 0.01 standard_rated included=false',
        'shipment 2 Washington 0.33 standard_rated included=false',
        'line 1 King 2.40 standard_rated included=false',
        'line 1 King 2.40 standard_rated included=false',
        'line 1 King County Regional Transit Authority 1.40 standard_rated included=false',
        'line 1 King County Regional Transit Authority 1.40 standard_rated included=false',
        'line 1 Seattle 0.25 standard_rated included=false',
        'line 1 Seattle 0.25 standard_rated included=false',
        'line 1 Washington 6.50 standard_rated included=false',
        'line 1 Washington 6.50 standard_rated included=false'
      ])
    end

    it 'refuses an address Stripe cannot place', vcr: { cassette_name: 'estimate/invalid_address' } do
      address = seattle_address(zipcode: '00000')
      cart = spree_carts(:empty).tap { |cart| cart.update!(ship_address: address, bill_address: address) }
      recorded_line_item(cart, price: 100)
      ship(cart, location: origin, cost: 10, id: RECORDED_FULFILLMENT_ID)
      message = nil

      with_recorded_requests do |sent|
        expect { provider.estimate(cart.reload) }.to raise_error(Spree::Tax::CalculationRefused) { |error| message = error.message }
        expect(sent.sole.dig(:customer_details, :address, :postal_code)).to eq('00000')
        expect(sent.sole[:line_items].sole).to include(amount: 10_000, quantity: 1)
      end

      expect(cart.tax_lines.reload.where(provider_id: 'stripe_tax')).to be_empty
      expect(message).to eq("Check the shipping address. We could not determine the customer's tax location based on the provided customer address.")
    end

      # The recording account is registered in Washington and California only.
      # Shipped from Washington, so this zero is the missing New York registration.
      # Stripe calls the state tax not_subject_to_tax and the city taxes not_collecting.
    it 'calls an unregistered destination not_collecting', vcr: { cassette_name: 'estimate/no_registration' } do
      seattle = warehouse(name: 'Seattle', city: 'Seattle', state_code: 'WA', zipcode: '98109', address1: '400 Broad St')
      cart = cart_for(city: 'New York', state_code: 'NY', zipcode: '10001')
      line = recorded_line_item(cart, price: 100)
      ship(cart, location: seattle, cost: 10, id: RECORDED_FULFILLMENT_ID)

      sent = []
      with_recorded_requests do |requests|
        provider.estimate(cart.reload)
        sent = requests
      end

      body = sent.sole
      expect(body[:line_items].sole).to include(reference: line.prefixed_id, amount: 10_000, quantity: 1, tax_behavior: 'exclusive')
      expect(body[:shipping_cost]).to include(amount: 1_000, tax_behavior: 'exclusive')
      expect(body.dig(:ship_from_details, :address, :postal_code)).to eq('98109')
      expect(body.dig(:customer_details, :address)).to include(postal_code: '10001', state: 'NY')
      expect(cart.tax_lines.sum(:amount)).to eq(0)
      expect(tax_snapshot(cart)).to eq([
        'shipment 1 Metropolitan Commuter Transportation District (New York City) 0.00 not_collecting included=false',
        'shipment 1 New York 0.00 not_collecting included=false',
        'shipment 1 New York 0.00 not_subject_to_tax included=false',
        'shipment 1 New York (New York) 0.00 not_collecting included=false',
        'line 1 Metropolitan Commuter Transportation District (New York City) 0.00 not_collecting included=false',
        'line 1 New York 0.00 not_collecting included=false',
        'line 1 New York 0.00 not_subject_to_tax included=false',
        'line 1 New York (New York) 0.00 not_collecting included=false'
      ])
    end
  end
end
