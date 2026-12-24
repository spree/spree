require 'spec_helper'

RSpec.describe SpreeAvalara::EstimateCacheKey do
  use_record_fixtures

  let(:integration) do
    SpreeAvalara::Integration.create!(
      store: @default_store,
      preferred_account_number: '2000000000',
      preferred_license_key: 'test_license_key',
      preferred_company_code: 'DEFAULT'
    )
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

  def key(**overrides)
    described_class.new(
      **{ owner: cart, items: [line_item], integration: integration }.merge(overrides)
    ).key
  end

  it 'is stable for an unchanged request' do
    expect(key).to eq(key)
  end

  it 'names the owner it priced, so two carts never share an entry' do
    other = spree_carts(:other_empty)

    expect(key).to include(cart.id.to_s)
    expect(key(owner: other, items: [])).not_to eq(key)
  end

  describe 'what changes the answer changes the key' do
    # Tax follows the ship address, but Avalara refuses a bill-to it cannot
    # resolve; a cached answer would let that address through to the filing.
    it 'the bill address' do
      before = key

      cart.update!(bill_address: Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '2 Lovely Street',
        company: 'Company',
        phone: '555-555-0199',
        city: 'Tacoma',
        state_code: 'WA',
        country_code: 'US',
        zipcode: '98402'
      ))

      expect(key).not_to eq(before)
    end

    it 'the tax address' do
      before_move = key
      cart.update!(ship_address: Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '3 Lovely Street',
        city: 'New York',
        company: 'Company',
        phone: '555-555-0199',
        state_code: 'CA',
        country_code: 'US',
        zipcode: '92614'
      ))

      expect(key).not_to eq(before_move)
    end

    # Serving the previous calculation would state prices the wrong way round.
    it 'whether the prices include tax' do
      expect(key(tax_inclusive: true)).not_to eq(key(tax_inclusive: false))
    end

    it 'the quantity' do
      before_change = key
      line_item.update!(quantity: 3)

      expect(key).not_to eq(before_change)
    end

    it 'the taxable basis' do
      before_change = key
      line_item.update!(price: 250)

      expect(key).not_to eq(before_change)
    end

    # A line item mirrors its variant's tax category on every save, so
    # reclassifying the product is what moves the line.
    it 'the item tax category' do
      before_change = key
      line_item.variant.update!(tax_category: Spree::TaxCategory.create!(
        name: 'Tax Category 1',
        store: @default_store,
        tax_code: 'PC040100'
      ))
      line_item.save!

      expect(key).not_to eq(before_change)
    end

    it 'the tax code of the item tax category, edited in place' do
      category = Spree::TaxCategory.create!(name: 'Tax Category 2', store: @default_store, tax_code: 'PC040100')
      line_item.variant.update!(tax_category: category)
      line_item.save!
      before_change = key

      category.update!(tax_code: 'PC040200')

      expect(key).not_to eq(before_change)
    end

    # The items go to the counter while the tax address stays the customer's.
    it 'collecting the order at a counter' do
      order = spree_orders(:draft)
      counter = Spree::StockLocation.create!(
        name: 'Location 1',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        pickup_enabled: true,
        address1: '200 N Spring St',
        city: 'Los Angeles',
        state_code: 'CA',
        zipcode: '90012',
        country_code: 'US'
      )
      before_pickup = key(owner: order, items: order.line_items.to_a)
      fulfillment = order.fulfillments.first
      fulfillment.delivery_rates.destroy_all
      fulfillment.add_delivery_method(Spree::DeliveryMethod.create!(
                                        name: 'Store pickup 1',
                                        fulfillment_provider: 'Spree::FulfillmentProvider::Pickup',
                                        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 0)
                                      ), true)
      order.update_columns(preferred_stock_location_id: counter.id)

      expect(key(owner: order.reload, items: order.line_items.to_a)).not_to eq(before_pickup)
    end

    it 'the address of the location it ships from, edited in place' do
      location = Spree::StockLocation.create!(
        name: 'Location 2',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        store: @default_store,
        default: true,
        country_code: 'US',
        state_code: 'CA'
      )
      before_change = key

      location.update!(zipcode: '94105')

      expect(key).not_to eq(before_change)
    end

    # Avalara applies the certificates it holds for the customer code.
    it 'the buyer signing in on the same cart' do
      before_change = key

      cart.update!(customer: spree_customers(:jane))

      expect(key).not_to eq(before_change)
    end

    it 'the buyer registration' do
      identifier = Spree::TaxIdentifier.new(kind: 'eu_vat', value: 'DE123456789')

      expect(key(tax_identifier: identifier)).not_to eq(key)
    end

    it 'an exemption claim' do
      exemption = Spree::TaxExemption.new(reason_code: 'RESALE', certificate_number: 'C-1')

      expect(key(exemptions: [exemption])).not_to eq(key)
    end

    it 'a line carved out of an exemption claim' do
      exemption = Spree::TaxExemption.new(reason_code: 'RESALE', certificate_number: 'C-1')
      carved = Spree::TaxExemption.new(reason_code: 'RESALE', certificate_number: 'C-1',
                                       item_overrides: [Spree::TaxExemption::ItemOverride.new(item_id: line_item.prefixed_id,
                                                                                               exempt: false)])

      expect(key(exemptions: [carved])).not_to eq(key(exemptions: [exemption]))
    end

    # Re-pointing the integration at production, or at another company, prices
    # differently under the same credentials.
    it 'the integration company code' do
      before_change = key
      integration.update!(preferred_company_code: 'OTHER')

      expect(key).not_to eq(before_change)
    end

    # Neither the integration nor the market is touched when a merchant adds
    # the code of the company a market sells as.
    it "the business entity's company code" do
      entity = Spree::BusinessEntity.create!(
        name: 'Acme Trading 1 GmbH',
        registration_number: 'HRB 123456',
        address: Spree::Address.new(address1: '1 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
        store: @default_store
      )
      before_change = key
      entity.set_external_id('avalara', 'SPARK-US')

      expect(key).not_to eq(before_change)
    end
  end
end
