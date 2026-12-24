require 'spec_helper'

RSpec.describe SpreeAvalara::TransactionPresenter do
  use_record_fixtures

  let(:integration) do
    SpreeAvalara::Integration.new(
      store: @default_store,
      preferred_account_number: '2000000000',
      preferred_license_key: 'test_license_key',
      preferred_company_code: 'SPARK'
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
  let(:cart) { spree_carts(:empty).tap { |cart| cart.update!(email: 'buyer@example.com', ship_address: address, bill_address: address) } }
  let!(:line_item) { Spree::LineItem.create!(variant: spree_variants(:shirt), quantity: 1, cart: cart, order: nil, price: 40) }

  def present(**overrides)
    described_class.new(
      **{ owner: cart, integration: integration, items: [line_item], type: 'SalesOrder' }.merge(overrides)
    ).call
  end

  it 'describes the sale Avalara is being asked about' do
    payload = present

    expect(payload[:type]).to eq('SalesOrder')
    expect(payload[:companyCode]).to eq('SPARK')
    expect(payload[:currencyCode]).to eq(cart.currency)
    expect(payload[:lines].map { |line| line[:number] }).to eq([line_item.prefixed_id])
  end

  it 'reports the sale under the Avalara company of the business entity that sells it' do
    Spree::BusinessEntity.create!(
      name: 'Acme Trading 1 GmbH',
      registration_number: 'HRB 123456',
      address: Spree::Address.new(address1: '1 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
      store: @default_store
    ).set_external_id('avalara', 'SPARK-US')

    expect(present[:companyCode]).to eq('SPARK-US')
  end

  # commit is meaningful precisely when false, so it must survive payload
  # construction rather than being compacted away as blank.
  it 'always states whether the document is committed' do
    expect(present).to have_key(:commit)
    expect(present[:commit]).to be(false)
    expect(present(commit: true)[:commit]).to be(true)
  end

  describe 'the document code' do
    # A quote is not a document, so Avalara assigns its own code.
    it 'is left to Avalara for a quote' do
      expect(present).not_to have_key(:code)
    end

    it 'is the order number when filing' do
      expect(present(type: 'SalesInvoice', code: 'R1001')[:code]).to eq('R1001')
    end
  end

  describe 'the buyer registration' do
    it 'is sent when the sale has one' do
      identifier = Spree::TaxIdentifier.new(kind: 'eu_vat', value: 'DE123456789')

      expect(present(tax_identifier: identifier)[:businessIdentificationNo]).to eq('DE123456789')
    end

    # Absent means consumer sale, which is the legally safe default; sending an
    # empty string would claim a registration that does not exist.
    it 'is omitted for a consumer sale' do
      expect(present).not_to have_key(:businessIdentificationNo)
    end
  end

  describe 'the purchase order number' do
    it 'is sent from the cart' do
      cart.update!(po_number: 'PO-4471')

      expect(present[:purchaseOrderNo]).to eq('PO-4471')
    end

    it 'is sent from the order' do
      order = spree_orders(:empty).tap { |order| order.update!(po_number: 'PO-8812') }

      expect(present(owner: order, items: [], type: 'SalesInvoice', code: order.number)[:purchaseOrderNo]).to eq('PO-8812')
    end

    it 'is omitted when the sale has none' do
      expect(present).not_to have_key(:purchaseOrderNo)
    end
  end

  describe 'the reporting location code' do
    def location(admin_name)
      Spree::StockLocation.create!(
        name: "Location #{SecureRandom.hex(3)}",
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        store: @default_store,
        country_code: 'US',
        state_code: 'CA',
        admin_name: admin_name
      )
    end

    it 'names the store location before any fulfillment exists' do
      location('WH-IRVINE').update!(default: true)

      expect(present[:reportingLocationCode]).to eq('WH-IRVINE')
    end

    it 'names every location the sale ships from, once each' do
      west = location('WH-WEST')
      east = location('WH-EAST')
      items = [west, east, west].map do |stock_location|
        Spree::Fulfillment.create!(cart: cart, stock_location: stock_location, cost: 100)
      end

      expect(present(items: items)[:reportingLocationCode]).to eq('WH-WEST,WH-EAST')
    end

    it 'is omitted when no location has an admin name' do
      location(nil).update!(default: true)

      expect(present).not_to have_key(:reportingLocationCode)
    end

    it 'is cut to the length Avalara accepts' do
      location('W' * 60).update!(default: true)

      expect(present[:reportingLocationCode]).to eq('W' * 50)
    end
  end

  describe 'addresses' do
    it 'ships to the tax address rather than re-deriving one' do
      expect(present[:addresses][:shipTo]).to include(city: 'Seattle', region: 'WA', postalCode: '98109')
    end

    # Each line is taxed at its own shipTo; the document's only has to read true.
    describe 'for an order collected at a counter' do
      let(:order) do
        spree_orders(:draft).tap { |order| order.update!(ship_address: address, bill_address: address) }
      end

      before do
        counter = Spree::StockLocation.create!(
          name: 'Location 2',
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
        fulfillment = order.fulfillments.first
        fulfillment.delivery_rates.destroy_all
        fulfillment.add_delivery_method(Spree::DeliveryMethod.create!(
                                          name: 'Store pickup 1',
                                          fulfillment_provider: 'Spree::FulfillmentProvider::Pickup',
                                          calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 0)
                                        ), true)
        order.update_columns(preferred_stock_location_id: counter.id)
        order.reload
      end

      it 'ships to the counter when every line is collected there' do
        payload = present(owner: order, items: order.line_items.to_a)

        expect(payload[:addresses][:shipTo]).to include(city: 'Los Angeles', region: 'CA', postalCode: '90012')
        expect(payload[:addresses][:billTo]).to include(city: 'Seattle')
      end

      # A line without a destination is taxed at the document's, which must not be a counter it never went to.
      it 'leaves the counter off when a line has no destination of its own' do
        order.update_columns(ship_address_id: nil, bill_address_id: nil)
        fee = Spree::Fee.create!(label: 'Handling fee', kind: 'handling', order: order, amount: 10)
        allow(order).to receive(:tax_address_for).and_call_original
        allow(order).to receive(:tax_address_for).with(fee).and_return(nil)

        payload = present(owner: order.reload, items: [*order.line_items, fee])

        expect(payload[:addresses]).not_to have_key(:shipTo)
      end

      it 'ships to the tax address when a line goes elsewhere' do
        fee = Spree::Fee.create!(label: 'Handling fee', kind: 'handling', order: order, amount: 10)

        payload = present(owner: order, items: [*order.line_items, fee])

        expect(payload[:addresses][:shipTo]).to include(city: 'Seattle', region: 'WA', postalCode: '98109')
      end
    end

    it 'bills to the bill address' do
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

      expect(present[:addresses][:billTo]).to include(city: 'Tacoma', postalCode: '98402')
    end

    it 'leaves the bill-to address out when the sale has none' do
      cart.update_column(:bill_address_id, nil)

      expect(present[:addresses]).not_to have_key(:billTo)
    end

    # Avalara refuses a document with no origin, and a cart has no fulfillment
    # until delivery is proposed — so the store's own location stands in.
    it 'ships from the store default location before any fulfillment exists' do
      Spree::StockLocation.create!(
        name: 'Location 3',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        store: @default_store,
        default: true,
        country_code: 'US',
        state_code: 'CA'
      )

      expect(cart.fulfillments).to be_empty
      expect(present[:addresses][:shipFrom]).to include(country: 'US', region: 'CA')
    end
  end

  describe 'the document date' do
    # A merchant closing a sale late on the 31st means their 31st.
    it 'is read in the store timezone' do
      allow(cart.store).to receive(:preferred_timezone).and_return('Australia/Sydney')
      late_utc = Time.utc(2026, 8, 31, 20, 0, 0)

      expect(present(tax_date: late_utc)[:date]).to eq('2026-09-01')
    end

    it 'defaults to today when the caller names no date' do
      expect(present[:date]).to eq(Time.current.in_time_zone(@default_store.preferred_timezone).to_date.iso8601)
    end
  end

  describe 'whether the prices include tax' do
    it 'states what core passed on every line' do
      expect(present(tax_inclusive: true)[:lines].map { |line| line[:taxIncluded] }).to eq([true])
    end

    # Filing passes nothing, so the sale's own market answers, as it did for
    # the estimate the customer was charged.
    it "asks the sale's market when core passed nothing" do
      allow(cart).to receive(:tax_inclusive?).and_return(true)

      expect(present[:lines].map { |line| line[:taxIncluded] }).to eq([true])
    end
  end

  describe 'exemption placement' do
    def exemption(**attributes)
      Spree::TaxExemption.new(**{ reason_code: 'RESALE', certificate_number: 'C-100' }.merge(attributes))
    end

    # One claim over the whole destination is an order-wide exemption, and saying
    # so once reads more clearly in the filing than repeating it per line.
    it 'goes on the document when one claim covers the whole order' do
      payload = present(exemptions: [exemption])

      expect(payload[:entityUseCode]).to eq('G')
      expect(payload[:exemptionNo]).to eq('C-100')
      expect(payload[:lines].sole).not_to have_key(:entityUseCode)
    end

    # The exemption block once assigned a local named `code`, one line below the
    # document code being read from the reader of the same name. It worked only
    # because the read is parsed first; either block moving would have filed the
    # sale under an entity use code instead of its own number.
    it 'keeps the document code alongside the exemption' do
      payload = present(code: 'R1001', exemptions: [exemption])

      expect(payload[:code]).to eq('R1001')
      expect(payload[:entityUseCode]).to eq('G')
    end

    it 'goes per line when the claim carves lines out' do
      override = Spree::TaxExemption::ItemOverride.new(item_id: line_item.prefixed_id, exempt: true,
                                                       reason_code: 'FEDERAL_GOV')
      payload = present(exemptions: [exemption(item_overrides: [override])])

      expect(payload).not_to have_key(:entityUseCode)
      expect(payload[:lines].sole).to include(entityUseCode: 'A', exemptionCode: 'C-100')
    end

    it 'goes per line when more than one certificate applies' do
      payload = present(exemptions: [exemption, exemption(reason_code: 'CHARITABLE', certificate_number: 'C-200')])

      expect(payload).not_to have_key(:entityUseCode)
      expect(payload[:lines].sole[:entityUseCode]).to eq('G')
    end

    # A certificate valid in one state does not claim the next.
    it 'ignores a claim scoped to another jurisdiction' do
      payload = present(exemptions: [exemption(country_code: 'US', state_code: 'CA')])

      expect(payload).not_to have_key(:entityUseCode)
      expect(payload[:lines].sole).not_to have_key(:entityUseCode)
    end

    # On the document a claim reaches every line, and a pickup's line goes to the counter.
    it "stays off the document when it does not cover a pickup line's counter" do
      order = spree_orders(:draft).tap { |order| order.update!(ship_address: address, bill_address: address) }
      counter = Spree::StockLocation.create!(
        name: 'Location 4',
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
      fulfillment = order.fulfillments.first
      fulfillment.delivery_rates.destroy_all
      fulfillment.add_delivery_method(Spree::DeliveryMethod.create!(
                                        name: 'Store pickup 2',
                                        fulfillment_provider: 'Spree::FulfillmentProvider::Pickup',
                                        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 0)
                                      ), true)
      order.update_columns(preferred_stock_location_id: counter.id)
      order.reload

      payload = present(owner: order, items: order.line_items.to_a,
                        exemptions: [exemption(country_code: 'US', state_code: 'WA')])

      expect(payload).not_to have_key(:entityUseCode)
      expect(payload[:lines].sole).not_to have_key(:entityUseCode)
    end

    it 'claims nothing when the sale has no exemption' do
      expect(present).not_to have_key(:entityUseCode)
      expect(present[:lines].sole).not_to have_key(:entityUseCode)
    end
  end
end
