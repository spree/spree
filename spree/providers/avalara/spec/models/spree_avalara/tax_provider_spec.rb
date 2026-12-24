require 'spec_helper'

RSpec.describe SpreeAvalara::TaxProvider do
  use_record_fixtures

  subject(:provider) { described_class.new }

  let!(:integration) do
    SpreeAvalara::Integration.create!(
      store: @default_store,
      preferred_account_number: '2000000000',
      preferred_license_key: 'test_license_key',
      preferred_company_code: 'DEFAULT'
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
  let(:client) { instance_double(SpreeAvalara::Client) }

  def response(tax: 8.25, line_number: line_item.prefixed_id)
    {
      'lines' => [{
        'lineNumber' => line_number, 'lineAmount' => 100.0, 'taxCalculated' => tax,
        'taxIncluded' => false, 'exemptAmount' => 0.0, 'exemptCertId' => 0, 'exemptNo' => '',
        'details' => [{ 'country' => 'US', 'region' => 'WA', 'taxName' => 'WA STATE TAX',
                        'taxType' => 'Sales', 'rate' => 0.0825, 'taxCalculated' => tax,
                        'nonTaxableAmount' => 0.0, 'rateTypeCode' => 'G' }]
      }]
    }
  end

  def return_shipped_item(received_quantity: 0, **attributes)
    Spree::Return.create!(
      order: spree_orders(:shipped),
      store: @default_store,
      stock_location: spree_stock_locations(:warehouse),
      return_line_items: [Spree::ReturnLineItem.new(
        fulfillment_item: spree_fulfillment_items(:shipped),
        line_item: spree_line_items(:shipped),
        variant: spree_variants(:shipped_goods),
        quantity: 1,
        received_quantity: received_quantity
      )],
      **attributes
    )
  end

  def exchange_shipped_item(received_quantity: 0, **attributes)
    Spree::Exchange.create!(
      order: spree_orders(:shipped),
      store: @default_store,
      stock_location: spree_stock_locations(:warehouse),
      exchange_line_items: [Spree::ExchangeLineItem.new(
        fulfillment_item: spree_fulfillment_items(:shipped),
        line_item: spree_line_items(:shipped),
        original_variant: spree_variants(:shipped_goods),
        new_variant: spree_variants(:cap),
        quantity: 1,
        received_quantity: received_quantity
      )],
      **attributes
    )
  end

  # The idempotency predicates are real logic, so the double delegates to a real
  # client rather than asserting a canned answer.
  let(:predicates) do
    SpreeAvalara::Client.new(account_number: 'a', license_key: 'b',
                             endpoint: SpreeAvalara::Integration::SANDBOX_ENDPOINT)
  end

  before do
    Rails.cache.clear
    allow(SpreeAvalara::Integration).to receive(:active_for!).with(@default_store).and_return(integration)
    allow(SpreeAvalara::Integration).to receive(:active_for).with(@default_store).and_return(integration)
    allow(integration).to receive(:client).and_return(client)
    allow(client).to receive(:create_transaction).and_return(response)
    allow(client).to receive(:company_exists?).and_return(true)
    allow(client).to receive(:duplicate_document_error?) { |error| predicates.duplicate_document_error?(error) }
    allow(client).to receive(:already_voided_error?) { |error| predicates.already_voided_error?(error) }
  end

  it 'registers itself as a selectable engine named after the service' do
    expect(Spree.tax_providers).to include(described_class)
    expect(described_class.display_name).to eq('Avalara AvaTax')
    expect(described_class.unsupported_capabilities).to eq([])
  end

  # A merchant adding an exemption reason is offered the codes AvaTax reads.
  it 'offers its entity use codes as exemption reason codes' do
    codes = described_class.to_api_hash(@default_store)[:exemption_reason_codes]

    expect(codes).to include({ value: 'G', label: 'RESALE' })
  end

  it 'writes one row per priced line' do
    provider.estimate(cart)

    row = cart.tax_lines.reload.sole
    expect(row.provider_id).to eq('avalara')
    expect(row.amount).to eq(8.25)
    expect(row.line_item_id).to eq(line_item.id)
    expect(row.taxability_reason).to eq('standard_rated')
  end

  # Replace-all set semantics: the second answer supersedes the first rather
  # than stacking on it.
  it 'replaces its rows rather than accumulating them' do
    provider.estimate(cart)
    allow(client).to receive(:create_transaction).and_return(response(tax: 9.5))
    Rails.cache.clear

    provider.estimate(cart)

    expect(cart.tax_lines.reload.map(&:amount)).to eq([9.5])
  end

  # The import VAT a landed-cost provider writes against a duty is not ours.
  it 'leaves another provider rows alone' do
    foreign = Spree::TaxLine.create!(
      rate: 0.05,
      label: 'Tax 5%',
      cart: cart,
      line_item: line_item,
      provider_id: 'internal',
      amount: 3
    )

    provider.estimate(cart)

    expect(cart.tax_lines.reload.pluck(:provider_id)).to contain_exactly('internal', 'avalara')
    expect(foreign.reload).to be_present
  end

  # Selling a gift card is a prepayment: the tax is due on what the card buys.
  it 'leaves a gift card line out of what Avalara taxes' do
    gift_card = spree_products(:cap).tap { |product| product.update!(gift_card: true) }
    gift_card_line = Spree::LineItem.create!(cart: cart, variant: gift_card.default_variant, quantity: 1, price: 50)
    gift_card_line.update_column(:pre_tax_amount, 0)
    sent = []
    allow(client).to receive(:create_transaction) do |body|
      sent << body.to_json
      response
    end

    provider.estimate(cart)

    expect(sent.sole).to include(line_item.prefixed_id)
    expect(sent.sole).not_to include(gift_card_line.prefixed_id)
    expect(cart.tax_lines.reload.pluck(:line_item_id)).to eq([line_item.id])
    expect(gift_card_line.reload.pre_tax_amount).to eq(50)
  end

  it 'records what the line is worth before tax' do
    # Start from a wrong value, so the example fails if nothing writes it.
    line_item.update_column(:pre_tax_amount, 0)

    provider.estimate(cart)

    expect(line_item.reload.pre_tax_amount).to eq(line_item.taxable_basis)
  end

  # Internal restores the full basis when no rate matches; sweeping has to do the
  # same, or an inclusive market keeps reporting a net figure for an item that is
  # no longer taxed at all.
  it 'restores the pre-tax amount when it sweeps and has nothing to say' do
    provider.estimate(cart)
    line_item.update_column(:pre_tax_amount, 1)
    cart.update!(ship_address: nil, bill_address: nil)

    provider.estimate(cart)

    expect(line_item.reload.pre_tax_amount).to eq(line_item.taxable_basis)
  end

  it 'takes included tax back out of the pre-tax amount' do
    included = response
    included['lines'].first['taxIncluded'] = true
    allow(client).to receive(:create_transaction).and_return(included)

    provider.estimate(cart)

    expect(line_item.reload.pre_tax_amount).to eq(line_item.taxable_basis - 8.25)
  end

  describe 'the response cache' do
    # The dummy app runs on :null_store, as test environments should, so the
    # cache needs a real store here to be observable at all.
    before { allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new) }

    it 'answers a repeated estimate without calling Avalara again' do
      provider.estimate(cart)
      provider.estimate(cart)

      expect(client).to have_received(:create_transaction).once
    end

    # A quote goes stale: rates change, certificates lapse, and Avalara is the
    # authority on both. The window exists to absorb the several calls one
    # recalculation makes, not to answer tomorrow's checkout — so the duration
    # is asserted, since nothing else here would notice it widening.
    it 'holds a quote only for minutes' do
      expect(SpreeAvalara::EstimateCacheKey::EXPIRES_IN).to be <= 15.minutes

      provider.estimate(cart)
      travel_to(Time.current + SpreeAvalara::EstimateCacheKey::EXPIRES_IN + 1.minute) do
        provider.estimate(cart)
      end

      expect(client).to have_received(:create_transaction).twice
    end

    # An address change can flip inclusiveness as well as the rate, so it has to
    # bust the key rather than serve the previous calculation.
    it 'prices again when the tax address changes' do
      provider.estimate(cart)
      cart.update!(ship_address: Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '2 Lovely Street',
        city: 'New York',
        company: 'Company',
        phone: '555-555-0199',
        state_code: 'CA',
        country_code: 'US',
        zipcode: '92614'
      ))

      provider.estimate(cart)

      expect(client).to have_received(:create_transaction).twice
    end
  end

  describe 'having no opinion' do
    # Asserting the absence of rows is not enough — that would also hold for an
    # implementation that asked Avalara and threw the answer away. A cart with no
    # address yet is most of a cart's life, and it must cost nothing.
    it 'never asks Avalara about a sale with nowhere to ship' do
      cart.update!(ship_address: nil, bill_address: nil)

      provider.estimate(cart.reload)

      expect(client).not_to have_received(:create_transaction)
      expect(cart.tax_lines.reload).to be_empty
    end

    # The counter is where the customer takes the goods, so a pickup needs no
    # address of the customer's to be taxed; skipping it charged nothing and
    # filed tax at placement.
    it "prices a pickup with no customer address at the counter" do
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
      order = spree_orders(:draft)
      fulfillment = order.fulfillments.first
      fulfillment.delivery_rates.destroy_all
      fulfillment.add_delivery_method(Spree::DeliveryMethod.create!(
                                        name: 'Store pickup 1',
                                        fulfillment_provider: 'Spree::FulfillmentProvider::Pickup',
                                        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 0)
                                      ), true)
      order.update_columns(preferred_stock_location_id: counter.id, ship_address_id: nil, bill_address_id: nil)
      sent = nil
      allow(client).to receive(:create_transaction) { |body| (sent = body) && { 'lines' => [] } }

      provider.estimate(order.reload)

      expect(sent[:lines].map { |line| line.dig(:addresses, :shipTo, :city) }).to all(eq('Los Angeles'))
    end

    it 'never asks Avalara when there is nothing to tax' do
      line_item.destroy!

      provider.estimate(cart.reload)

      expect(client).not_to have_received(:create_transaction)
    end

    it 'sweeps rows it wrote earlier once the address goes away' do
      provider.estimate(cart)
      expect(cart.tax_lines.reload).to be_present

      cart.update!(ship_address: nil, bill_address: nil)
      provider.estimate(cart.reload)

      expect(cart.tax_lines.reload).to be_empty
    end
  end

  # An integration is an operational toggle — connected at one stage, switched
  # off to rotate credentials, switched on again. None of that may decide whether
  # a customer can shop, so a disconnected provider has no opinion.
  describe 'when nothing is connected' do
    before { allow(SpreeAvalara::Integration).to receive(:active_for).with(@default_store).and_return(nil) }

    it 'lets an estimate through without asking Avalara' do
      expect { provider.estimate(cart) }.not_to raise_error
      expect(client).not_to have_received(:create_transaction)
      expect(cart.tax_lines.reload).to be_empty
    end

    it 'clears rows it wrote while it was connected' do
      allow(SpreeAvalara::Integration).to receive(:active_for).with(@default_store).and_return(integration)
      provider.estimate(cart)
      expect(cart.tax_lines.reload).to be_present

      allow(SpreeAvalara::Integration).to receive(:active_for).with(@default_store).and_return(nil)
      provider.estimate(cart.reload)

      expect(cart.tax_lines.reload).to be_empty
      expect(line_item.reload.pre_tax_amount).to eq(line_item.taxable_basis)
    end

    # Refusing to complete an order the customer has already paid for is worse
    # than a sale the merchant files by hand.
    it 'lets an order be placed without filing it' do
      order = spree_orders(:empty).tap { |order| order.update!(completed_at: Time.current) }

      expect { provider.commit(order) }.not_to raise_error
    end

    it 'has nothing to credit' do
      order = spree_orders(:empty).tap { |order| order.update!(completed_at: Time.current) }

      expect { provider.refund(order, []) }.not_to raise_error
    end

    # No tax at all is visible; the reason for it is not, so it is reported.
    it 'reports the misconfiguration where errors are collected' do
      expect(Rails.error).to receive(:report).with(instance_of(SpreeAvalara::NotConfiguredError), any_args)

      provider.estimate(cart)
    end
  end

  describe 'failing closed on a service failure' do

    # Under-collecting silently is the failure mode this avoids.
    it 'raises rather than writing no rows when Avalara refuses' do
      allow(client).to receive(:create_transaction).
        and_raise(SpreeAvalara::RequestError.new('Company not found.', status: 400))

      # Reported in core's vocabulary: Avalara answered and refused, so the
      # caller can say what was wrong instead of asking for a retry that cannot
      # work.
      expect { provider.estimate(cart) }.to raise_error(Spree::Tax::CalculationRefused, /Company not found/)
    end

    describe 'naming the address Avalara refused' do
      let(:sent) do
        { shipFrom: { line1: '100 Ravine Lane NE' }, shipTo: { line1: '350 5th Ave' }, billTo: { line1: '9999 Nowhere Blvd' } }
      end

      def refusal(refers_to, request: { addresses: sent })
        details = { 'message' => 'Zip is not valid for the state.',
                    'details' => [{ 'refersTo' => refers_to, 'message' => 'Zip is not valid for the state.' }] }
        SpreeAvalara::RequestError.new('Zip is not valid for the state.', status: 400, details: details, request: request)
      end

      def refused_with(error)
        allow(client).to receive(:create_transaction).and_raise(error)
        provider.estimate(cart)
      rescue Spree::Tax::CalculationRefused => e
        e.message
      end

      it 'names the billing address' do
        expect(refused_with(refusal('Addresses[2]; Line["li_1"] : CA 10001'))).
          to eq('Check the billing address. Zip is not valid for the state.')
      end

      it 'names the shipping address' do
        expect(refused_with(refusal('Addresses[1]; Line["li_1"] : CA 10001'))).
          to eq('Check the shipping address. Zip is not valid for the state.')
      end

      # Avalara numbers each distinct address once, so a bill-to that repeats the
      # ship-to takes no number of its own.
      it 'names the shipping address when billing repeats it' do
        request = { addresses: sent.merge(billTo: sent[:shipTo]) }

        expect(refused_with(refusal('Addresses[1] : CA 10001', request: request))).
          to eq('Check the shipping address. Zip is not valid for the state.')
      end

      # A line's own origin is numbered after the document's distinct addresses.
      it "leaves Avalara's message alone for a line's own origin" do
        request = { addresses: sent.merge(billTo: sent[:shipTo]) }

        expect(refused_with(refusal('Addresses[2]; Line["li_2"] : CA 10001', request: request))).
          to eq('Zip is not valid for the state.')
      end

      # Avalara counts only the addresses sent, so the billing address moves up.
      it 'counts without an origin' do
        request = { addresses: sent.except(:shipFrom) }

        expect(refused_with(refusal('Addresses[1] : CA 10001', request: request))).
          to eq('Check the billing address. Zip is not valid for the state.')
      end

      it 'reads a filing, which nests its transaction' do
        request = { createTransactionModel: { addresses: sent } }

        expect(refused_with(refusal('Addresses[2] : CA 10001', request: request))).
          to eq('Check the billing address. Zip is not valid for the state.')
      end

      # The origin is the merchant's stock location, which a customer cannot correct.
      it "leaves Avalara's message alone for the origin" do
        expect(refused_with(refusal('Addresses[0] : WA 98110'))).to eq('Zip is not valid for the state.')
      end

      it "leaves Avalara's message alone when it names no address" do
        expect(refused_with(refusal('Line["li_1"]'))).to eq('Zip is not valid for the state.')
      end

      # The counter an order is collected from is the merchant's to correct.
      it "leaves Avalara's message alone for the counter in shipTo" do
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
        order = spree_orders(:draft)
        fulfillment = order.fulfillments.first
        fulfillment.delivery_rates.destroy_all
        fulfillment.add_delivery_method(Spree::DeliveryMethod.create!(
                                          name: 'Store pickup 2',
                                          fulfillment_provider: 'Spree::FulfillmentProvider::Pickup',
                                          calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 0)
                                        ), true)
        order.update_columns(preferred_stock_location_id: counter.id)
        request = { addresses: sent.merge(shipTo: SpreeAvalara::AddressPresenter.new(counter.address).call) }
        allow(client).to receive(:create_transaction).and_raise(refusal('Addresses[1] : CA 90012', request: request))

        expect { provider.estimate(order.reload) }.
          to raise_error(Spree::Tax::CalculationRefused, 'Zip is not valid for the state.')
      end

      # shipTo carries the tax address, which is the bill address in such a store.
      it 'names the billing address for shipTo when tax follows the bill address' do
        allow(Spree::StorePreferences).to receive(:read).and_call_original
        allow(Spree::StorePreferences).to receive(:read).with(anything, :tax_using_ship_address).and_return(false)
        cart.update!(bill_address: Spree::Address.create!(
          first_name: 'John',
          last_name: 'Doe',
          address1: '3 Lovely Street',
          company: 'Company',
          phone: '555-555-0199',
          city: 'Tacoma',
          state_code: 'WA',
          country_code: 'US',
          zipcode: '98402'
        ))

        expect(refused_with(refusal('Addresses[1]; Line["li_1"] : WA 98402'))).
          to eq('Check the billing address. Zip is not valid for the state.')
      end
    end

    it 'reports a service it could not reach as unavailable, so a retry is worth offering' do
      allow(integration.client).to receive(:create_transaction).
        and_raise(SpreeAvalara::RequestError.new('Failed to open TCP connection', status: nil))

      expect { provider.estimate(cart) }.to raise_error(Spree::Tax::ProviderUnavailable)
    end

    it 'reports Avalara-side faults as unavailable too' do
      allow(integration.client).to receive(:create_transaction).
        and_raise(SpreeAvalara::RequestError.new('AvaTax request failed with status 503', status: 503))

      expect { provider.estimate(cart) }.to raise_error(Spree::Tax::ProviderUnavailable)
    end

    # Rate limiting and a timeout arrive as 4xx but describe a moment, not the
    # request: telling a shopper their address is wrong when the next attempt
    # would have worked sends them to fix something that is not broken.
    it 'treats being rate limited as worth retrying' do
      allow(integration.client).to receive(:create_transaction).
        and_raise(SpreeAvalara::RequestError.new('Too many requests', status: 429))

      expect { provider.estimate(cart) }.to raise_error(Spree::Tax::ProviderUnavailable)
    end

    it 'treats a timeout Avalara reported itself as worth retrying' do
      allow(integration.client).to receive(:create_transaction).
        and_raise(SpreeAvalara::RequestError.new('Request timeout', status: 408))

      expect { provider.estimate(cart) }.to raise_error(Spree::Tax::ProviderUnavailable)
    end

    # Reported in core's vocabulary like every other failure: left as this
    # gem's own error it escaped the contract and reached the customer as a
    # 500, which a storefront cannot tell from a platform bug.
    it 'reports a line that was never sent as a provider failure' do
      allow(client).to receive(:create_transaction).and_return(response(line_number: 'li_never_sent'))

      expect { provider.estimate(cart) }.to raise_error(Spree::Tax::ProviderUnavailable, /never sent/)
    end
  end

  describe '.available_for_store?' do
    before { allow(SpreeAvalara::Integration).to receive(:active_for).and_call_original }

    it 'is selectable while the integration is connected' do
      expect(described_class.available_for_store?(@default_store)).to be(true)
    end

    it 'is not selectable once the integration is switched off' do
      integration.update!(active: false)

      expect(described_class.available_for_store?(@default_store)).to be(false)
    end
  end

  describe '.tax_codes' do
    before do
      allow(client).to receive(:list_tax_codes).
        and_return([{ 'taxCode' => 'PC040100', 'description' => 'Clothing and related products (B2C)' }])
    end

    it "answers Avalara's matching codes" do
      expect(described_class.tax_codes(@default_store, query: 'Cloth')).to eq(
        [{ code: 'PC040100', description: 'Clothing and related products (B2C)' }]
      )
      expect(client).to have_received(:list_tax_codes).with('Cloth')
    end

    it 'asks Avalara once for a search repeated while typing' do
      # The dummy app runs on :null_store, so the cache needs a real store here.
      allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)

      described_class.tax_codes(@default_store, query: 'Cloth')
      described_class.tax_codes(@default_store, query: 'cloth')

      expect(client).to have_received(:list_tax_codes).once
    end

    it 'searches nothing with nothing connected' do
      allow(SpreeAvalara::Integration).to receive(:active_for).with(@default_store).and_return(nil)

      expect(described_class.tax_codes(@default_store, query: 'cloth')).to eq([])
      expect(client).not_to have_received(:list_tax_codes)
    end

    it 'reports an Avalara that cannot be reached as unavailable' do
      allow(client).to receive(:list_tax_codes).and_raise(SpreeAvalara::RequestError.new('timeout', status: nil))

      expect { described_class.tax_codes(@default_store, query: 'cloth') }.to raise_error(Spree::Tax::ProviderUnavailable)
    end

    it 'offers the search to the admin' do
      expect(described_class.tax_code_lookup?).to be(true)
    end
  end

  describe '#commit' do
    let(:order) { spree_orders(:empty).tap { |order| order.update!(completed_at: Time.current, ship_address: address, bill_address: address) } }
    let!(:order_line) { Spree::LineItem.create!(variant: spree_variants(:cap), quantity: 1, order: order, cart: nil, price: 100) }

    before { allow(client).to receive(:create_or_adjust_transaction).and_return('id' => 987_654) }

    it 'files the sale and keeps the document id on the order' do
      provider.commit(order)

      expect(client).to have_received(:create_or_adjust_transaction) do |args|
        model = args[:createTransactionModel]
        expect(model[:type]).to eq('SalesInvoice')
        expect(model[:code]).to eq(order.number)
      end
      expect(order.reload.metadata['avalara_transaction_id']).to eq('987654')
    end

    describe 'the company the sale is filed under' do
      let!(:entity) do
        Spree::BusinessEntity.create!(
          name: 'Acme Trading 1 GmbH',
          registration_number: 'HRB 123456',
          address: Spree::Address.new(address1: '1 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
          store: @default_store
        ).tap { |record| record.set_external_id('avalara', 'US-INC') }
      end

      let(:filed_companies) { [] }

      before do
        allow(client).to receive(:create_or_adjust_transaction) do |args|
          filed_companies << args[:createTransactionModel][:companyCode]
          { 'id' => 987_654 }
        end
      end

      it "is the business entity's, and is kept on the order" do
        provider.commit(order)

        expect(filed_companies).to eq(['US-INC'])
        expect(order.reload.metadata).to include('avalara_company_code' => 'US-INC', 'avalara_transaction_id' => '987654')
      end

      # A replay adjusts the document it filed, wherever the settings point by then.
      it 'stays the same when the sale is filed again after the code changed' do
        provider.commit(order)
        entity.set_external_id('avalara', 'US-RENAMED')

        provider.commit(order.reload)

        expect(filed_companies).to eq(%w[US-INC US-INC])
      end

      # Recorded before the call, so a retry and the sale's credits name the
      # same company however the first attempt ended.
      it 'is kept on the order when the document turns out to be filed already' do
        refusal = SpreeAvalara::RequestError.new('Document already exists.', status: 400, details: { 'code' => 'DocumentAlreadyExists' })
        allow(client).to receive(:create_or_adjust_transaction).and_raise(refusal)

        provider.commit(order)

        expect(order.reload.metadata).to include('avalara_company_code' => 'US-INC')
      end

      # Another system files the sale, but an exchange's replacement is still quoted here.
      it 'is kept on the order when the merchant does not record documents' do
        integration.preferred_document_recording = 'none'

        provider.commit(order)

        expect(filed_companies).to be_empty
        expect(order.reload.metadata).to include('avalara_company_code' => 'US-INC')
      end

      it 'is not recorded with nothing connected' do
        allow(SpreeAvalara::Integration).to receive(:active_for).with(@default_store).and_return(nil)

        provider.commit(order)

        expect(order.reload.metadata).not_to have_key('avalara_company_code')
      end
    end

    # Completion is replayable, so filing the same code twice is the success it
    # describes rather than an error to surface.
    # A replay cannot learn the document id — the refusal carries none — so what
    # matters is that it does not raise and does not invent one. Void and refund
    # key on the order number, not this value.
    it 'treats an already-filed document as success' do
      allow(client).to receive(:create_or_adjust_transaction).
        and_raise(SpreeAvalara::RequestError.new('Document already exists.', status: 400,
                                                 details: { 'code' => 'DocumentAlreadyExists' }))

      expect { provider.commit(order) }.not_to raise_error
      expect(order.reload.metadata['avalara_transaction_id']).to be_nil
    end

    # The presenter spec is handed an identifier directly, so nothing covered the
    # link that matters here: commit reading the order's own frozen registration
    # and putting it on the document. That is what decides whether an EU B2B sale
    # is treated as reverse-charged.
    it "files the sale under the buyer's own registration" do
      order.create_tax_identifier!(kind: 'eu_vat', value: 'DE136695976')

      provider.commit(order.reload)

      expect(client).to have_received(:create_or_adjust_transaction) do |args|
        expect(args[:createTransactionModel][:businessIdentificationNo]).to eq('DE136695976')
      end
    end

    it 'claims no registration for a consumer sale' do
      provider.commit(order)

      expect(client).to have_received(:create_or_adjust_transaction) do |args|
        expect(args[:createTransactionModel]).not_to have_key(:businessIdentificationNo)
      end
    end

    # The preference sets the document's status at Avalara, not whether the sale
    # is filed: false records it as Saved rather than Committed, so it stays out
    # of Avalara's filings until something commits it. Confirmed against the
    # sandbox — both settings file a document and compute the same tax.
    it 'files the sale uncommitted when the merchant records without committing' do
      integration.preferred_document_recording = 'save'

      provider.commit(order)

      expect(client).to have_received(:create_or_adjust_transaction) do |args|
        expect(args[:createTransactionModel][:commit]).to be(false)
        expect(args[:createTransactionModel][:type]).to eq('SalesInvoice')
      end
      expect(order.reload.metadata['avalara_transaction_id']).to eq('987654')
    end

    it 'raises on any other refusal' do
      allow(client).to receive(:create_or_adjust_transaction).
        and_raise(SpreeAvalara::RequestError.new('Company not found.', status: 400,
                                                 details: { 'code' => 'EntityNotFoundError' }))

      expect { provider.commit(order) }.to raise_error(Spree::Tax::CalculationRefused)
    end

    # Another system records the sale, so nothing is filed here.
    it 'files nothing when the merchant does not record documents' do
      integration.preferred_document_recording = 'none'

      provider.commit(order)

      expect(client).not_to have_received(:create_or_adjust_transaction)
      expect(order.reload.metadata['avalara_transaction_id']).to be_nil
    end
  end

  describe '#void' do
    let(:order) { spree_orders(:empty).tap { |order| order.update!(completed_at: Time.current) } }

    before { allow(client).to receive(:void_transaction).and_return('status' => 'Cancelled') }

    it 'reverses the document by its order number' do
      provider.void(order)

      expect(client).to have_received(:void_transaction).with(order.number, company_code: integration.preferred_company_code)
    end

    # Avalara looks a document up inside one company: asked in another, it
    # answers that there is none, which reads as nothing left to void.
    it 'reverses the document in the company it was filed under' do
      Spree::BusinessEntity.create!(
        name: 'Acme Trading 2 GmbH',
        registration_number: 'HRB 123456',
        address: Spree::Address.new(address1: '2 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
        store: @default_store
      ).set_external_id('avalara', 'US-NEW')
      order.update_column(:metadata, { 'avalara_company_code' => 'US-OLD' })

      provider.void(order)

      expect(client).to have_received(:void_transaction).with(order.number, company_code: 'US-OLD')
    end

    # Placed before orders recorded their company, when every sale went to the
    # integration's.
    it "reverses a sale that records no company in the integration's" do
      Spree::BusinessEntity.create!(
        name: 'Acme Trading 3 GmbH',
        registration_number: 'HRB 123456',
        address: Spree::Address.new(address1: '3 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
        store: @default_store
      ).set_external_id('avalara', 'US-NEW')

      provider.void(order)

      expect(client).to have_received(:void_transaction).with(order.number, company_code: integration.preferred_company_code)
    end

    # Nothing was filed through an integration that is not connected.
    it 'has nothing to reverse without a connected integration' do
      allow(SpreeAvalara::Integration).to receive(:active_for).with(@default_store).and_return(nil)

      expect { provider.void(order) }.not_to raise_error
      expect(client).not_to have_received(:void_transaction)
    end

    it 'voids nothing when the merchant does not record documents' do
      integration.preferred_document_recording = 'none'

      provider.void(order)

      expect(client).not_to have_received(:void_transaction)
    end

    it 'treats an already-voided document as success' do
      allow(client).to receive(:void_transaction).
        and_raise(SpreeAvalara::RequestError.new('The transaction has already been cancelled.', status: 400,
                                                 details: { 'code' => 'TransactionAlreadyCancelled' }))

      expect { provider.void(order) }.not_to raise_error
    end

    # A document that was never filed leaves the ledger where the caller wanted it.
    it 'treats a document Avalara never filed as voided' do
      allow(client).to receive(:void_transaction).
        and_raise(SpreeAvalara::RequestError.new('Document not found.', status: 404,
                                                 details: { 'code' => 'EntityNotFoundError' }))

      expect { provider.void(order) }.not_to raise_error
    end

    # Raised as a provider error, which Spree::Orders::Cancel reports without
    # undoing the cancellation.
    it 'reports an outage as the engine being unavailable' do
      allow(client).to receive(:void_transaction).
        and_raise(SpreeAvalara::RequestError.new('Service Unavailable', status: 503))

      expect { provider.void(order) }.to raise_error(Spree::Tax::ProviderUnavailable, 'Service Unavailable')
    end
  end

  describe '#estimate_refund' do
    let(:return_record) { return_shipped_item }
    let(:order) { return_record.order }
    let(:line) { return_record.return_line_items.first }

    # Avalara would quote the credit at today's rates; the customer is owed
    # what the sale charged, which only the sale's own rows know.
    it 'gives back the share of the tax the sale charged, without asking Avalara' do
      line.line_item.update_columns(quantity: 2)
      Spree::TaxLine.create!(
        rate: 0.05,
        label: 'Tax 5%',
        line_item: line.line_item,
        order: order,
        amount: 3.30,
        provider_id: 'avalara'
      )

      provider.estimate_refund(order, [line])

      expect(line.tax_lines.credits.sole).to have_attributes(amount: 1.65, provider_id: 'avalara')
      expect(client).not_to have_received(:create_transaction)
    end
  end

  describe '#estimate_replacement' do
    let(:exchange) { exchange_shipped_item }
    let(:order) { exchange.order }
    let(:line) { exchange.exchange_line_items.first }

    before { allow(client).to receive(:create_transaction).and_return(response(tax: 2.5, line_number: line.prefixed_id)) }

    it 'quotes the replacement as a sale and writes its tax on the exchange line' do
      provider.estimate_replacement(order, [line])

      expect(client).to have_received(:create_transaction) do |model|
        expect(model[:type]).to eq('SalesOrder')
        expect(model[:lines].sole).to include(number: line.prefixed_id, quantity: 1, amount: line.taxable_basis)
      end
      expect(line.tax_lines.charges.sole).to have_attributes(amount: 2.5, provider_id: 'avalara', order: order)
      expect(order.tax_lines.reload).to be_empty
    end

    it 'leaves the credit for the units coming back alone' do
      credit = Spree::TaxLine.create!(
        rate: 0.05,
        label: 'Tax 5%',
        provider_id: 'internal',
        order: order,
        line_item: nil,
        exchange_line_item: line,
        credit: true,
        amount: 1
      )

      provider.estimate_replacement(order, [line])

      expect(line.tax_lines.credits).to eq([credit])
    end

    it 'writes nothing once nothing ships' do
      provider.estimate_replacement(order, [line])
      exchange.update!(status: 'canceled')

      provider.estimate_replacement(order, [line])

      expect(line.tax_lines.reload).to be_empty
      expect(client).to have_received(:create_transaction).once
    end

    it 'refuses rather than leave the replacement untaxed when Avalara cannot answer' do
      allow(client).to receive(:create_transaction).and_raise(SpreeAvalara::RequestError.new('timeout', status: nil))

      expect { provider.estimate_replacement(order, [line]) }.to raise_error(Spree::Tax::ProviderUnavailable)
    end

    # Collected at a counter, the order needs no customer address to be taxed.
    it 'quotes the replacement for a pickup with no customer address at the counter' do
      counter = Spree::StockLocation.create!(
        name: 'Location 3',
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
      order.fulfillments.each do |fulfillment|
        fulfillment.delivery_rates.destroy_all
        fulfillment.add_delivery_method(Spree::DeliveryMethod.create!(
                                          name: "Store pickup #{SecureRandom.hex(3)}",
                                          fulfillment_provider: 'Spree::FulfillmentProvider::Pickup',
                                          calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 0)
                                        ), true)
      end
      order.update_columns(preferred_stock_location_id: counter.id, ship_address_id: nil, bill_address_id: nil)

      provider.estimate_replacement(order.reload, [line])

      expect(client).to have_received(:create_transaction)
    end

    it 'has no opinion with nothing connected' do
      allow(SpreeAvalara::Integration).to receive(:active_for).with(@default_store).and_return(nil)

      provider.estimate_replacement(order, [line])

      expect(line.tax_lines.reload).to be_empty
      expect(client).not_to have_received(:create_transaction)
    end

    it 'quotes under the company the sale was made under when another system files it' do
      Spree::BusinessEntity.create!(
        name: 'Acme Trading 4 GmbH',
        registration_number: 'HRB 123456',
        address: Spree::Address.new(address1: '4 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
        store: @default_store
      ).set_external_id('avalara', 'US-INC')
      integration.preferred_document_recording = 'none'
      provider.commit(order)

      provider.estimate_replacement(order.reload, [line])

      expect(client).to have_received(:create_transaction) do |model|
        expect(model[:companyCode]).to eq('US-INC')
      end
    end
  end

  describe '#commit_replacement' do
    let(:exchange) do
      exchange_shipped_item(received_quantity: 1, status: 'received', approved_at: 1.day.ago, received_at: Time.current)
    end
    let(:order) { exchange.order }
    let(:lines) { exchange.exchange_line_items.to_a }

    before { allow(client).to receive(:create_or_adjust_transaction).and_return('id' => 1) }

    # The credit for the units coming back is a ReturnInvoice keyed to the
    # exchange, so the replacement needs a code of its own.
    it 'files the replacement as a sale keyed to the exchange' do
      provider.commit_replacement(order, lines)

      expect(client).to have_received(:create_or_adjust_transaction) do |args|
        model = args[:createTransactionModel]
        expect(model[:type]).to eq('SalesInvoice')
        expect(model[:code]).to eq("#{order.number}-#{exchange.number}-REPLACEMENT")
        expect(model[:lines].sole[:number]).to eq(lines.first.prefixed_id)
      end
    end

    it 'dates the replacement when the exchange was fulfilled, however late it is filed' do
      exchange.update_columns(fulfilled_at: Time.utc(2026, 5, 4, 12))

      travel_to(Time.utc(2026, 6, 20, 12)) { provider.commit_replacement(order, lines) }

      expect(client).to have_received(:create_or_adjust_transaction) do |args|
        expect(args[:createTransactionModel][:date]).to eq('2026-05-04')
      end
    end

    it 'treats a replayed filing as success' do
      allow(client).to receive(:create_or_adjust_transaction).
        and_raise(SpreeAvalara::RequestError.new('Document already exists.', status: 400,
                                                 details: { 'code' => 'DocumentAlreadyExists' }))

      expect { provider.commit_replacement(order, lines) }.not_to raise_error
    end

    it 'files nothing when the merchant does not record documents' do
      integration.preferred_document_recording = 'none'

      provider.commit_replacement(order, lines)

      expect(client).not_to have_received(:create_or_adjust_transaction)
    end
  end

  describe '#refund' do
    let(:return_record) do
      return_shipped_item(received_quantity: 1, status: 'received', approved_at: 1.day.ago, received_at: Time.current)
    end
    let(:order) { return_record.order }
    let(:line) { return_record.return_line_items.first }

    before do
      Spree::TaxLine.create!(
        rate: 0.05,
        label: 'Tax 5%',
        provider_id: 'internal',
        order: order,
        line_item: nil,
        return_line_item: line,
        credit: true,
        amount: 1.5
      )
      allow(client).to receive(:create_transaction).and_return('id' => 5)
    end

    it 'credits the lines with the tax their credit rows gave back' do
      provider.refund(order, [line])

      expect(client).to have_received(:create_transaction) do |model|
        expect(model[:type]).to eq('ReturnInvoice')
        expect(model[:code]).to eq("#{order.number}-#{return_record.number}")
        expect(model[:lines].sole[:taxOverride]).to include(type: 'TaxAmount', taxAmount: -1.5)
      end
    end

    # The same refund path serves claims, whose lines have no received count.
    it 'keys a claim credit to the claim' do
      claimed = spree_line_items(:other_shipped)
      claim = Spree::Claim.create!(
        order: claimed.order,
        store: @default_store,
        status: 'approved',
        approved_at: Time.current,
        claim_line_items: [Spree::ClaimLineItem.new(
          line_item: claimed,
          variant: claimed.variant,
          quantity: 1,
          refund_amount: claimed.price
        )]
      )

      provider.refund(claim.order, claim.claim_line_items.to_a)

      expect(client).to have_received(:create_transaction) do |model|
        expect(model[:code]).to eq("#{claim.order.number}-#{claim.number}")
      end
    end

    it 'credits nothing when the merchant does not record documents' do
      integration.preferred_document_recording = 'none'

      provider.refund(order, [line])

      expect(client).not_to have_received(:create_transaction)
    end

    it 'files nothing when nothing went back' do
      provider.refund(order, [line], amount: 0)

      expect(client).not_to have_received(:create_transaction)
    end

    it 'treats a replayed credit as success' do
      allow(client).to receive(:create_transaction).
        and_raise(SpreeAvalara::RequestError.new('Document already exists.', status: 400,
                                                 details: { 'code' => 'DocumentAlreadyExists' }))

      expect { provider.refund(order, [line]) }.not_to raise_error
    end
  end

  it 'has no opinion on the tax of a service the platform supplies' do
    expect(provider.service_tax_rate(address: address, store: @default_store)).to be_nil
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

    it 'names each location missing part of its address in one issue' do
      location(name: 'No street', address1: '')
      location(name: 'No city', city: nil)
      location(name: 'No postal code', zipcode: '')
      location(name: 'No country', country_code: nil, state_code: nil)
      location(name: 'Complete')

      issue = described_class.setup_issues(store).sole
      expect(issue[:key]).to eq('origin_address_incomplete')
      expect(issue[:label]).to eq('No city, No country, No postal code, and No street have no full address, ' \
                                  'so Avalara cannot tax orders shipped from them')
      expect(issue[:description]).to include('Settings → Stock locations')
      expect(issue[:highlights]).to contain_exactly('No street', 'No city', 'No postal code', 'No country')
    end

    it 'names a US location without a state' do
      location(name: 'Stateless', state_code: nil, state_name: nil)

      expect(described_class.setup_issues(store).sole[:label]).to start_with('Stateless has no full address')
    end

    it 'says so when the store has no location of its own' do
      location(name: 'Seller depot', seller: spree_sellers(:newcomer))

      issue = described_class.setup_issues(store).sole
      expect(issue[:key]).to eq('origin_missing')
      expect(issue[:label]).to include('no stock location of its own')
      expect(issue[:description]).to include('Settings → Stock locations')
    end

    it "ignores sellers' locations and inactive ones" do
      location(name: 'Main', default: true)
      location(name: 'Retired', address1: '', active: false)
      location(name: 'Seller depot', address1: '', seller: spree_sellers(:newcomer))

      expect(described_class.setup_issues(store)).to eq([])
    end

    it 'names an inactive default location, which a cart still ships from' do
      location(name: 'Dormant default', address1: '', active: false, default: true)

      expect(described_class.setup_issues(store).sole[:label]).to start_with('Dormant default has no full address')
    end

    it 'names a location with a state name but no state code, which Avalara never receives' do
      location(name: 'Named state', state_code: nil, state_name: 'California')

      expect(described_class.setup_issues(store).sole[:label]).to start_with('Named state has no full address')
    end

    # Validation refuses such a code today; rows written before it may hold one.
    it 'names a location in a country Spree does not know' do
      location(name: 'Nowhere').update_columns(country_code: 'ZZ', state_code: nil)

      expect(described_class.setup_issues(store).sole[:label]).to start_with('Nowhere has no full address')
    end

    describe 'company codes' do
      let!(:us_entity) do
        Spree::BusinessEntity.create!(
          registration_number: 'HRB 123456',
          address: Spree::Address.new(address1: '5 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
          store: store,
          name: 'Northwind Inc'
        )
      end
      let!(:us_market) do
        Spree::Market.create!(
          countries: [Spree::Country.by_iso('FR')],
          currency: 'USD',
          default_locale: 'en',
          store: store,
          name: 'Americas',
          tax_provider: described_class.name
        )
      end

      before do
        location(name: 'Main warehouse')
        # Nothing is connected for this store, so its codes are recorded unchecked.
        allow(SpreeAvalara::Integration).to receive(:active_for).with(store).and_return(nil)
      end

      def eu_market(**attributes)
        Spree::Market.create!(
          {
            countries: [Spree::Country.by_iso('DE')],
            currency: 'EUR',
            default_locale: 'de',
            tax_inclusive: true,
            store: store,
            name: 'Europe',
            tax_provider: described_class.name
          }.merge(attributes)
        )
      end

      # Everything is reported under the integration's code, as it always was.
      it 'finds nothing while the store sells as one company' do
        eu_market

        expect(described_class.setup_issues(store)).to eq([])
      end

      it 'names the markets whose business entity has no code once the store sells as several' do
        eu_entity = Spree::BusinessEntity.create!(
          registration_number: 'HRB 123456',
          address: Spree::Address.new(address1: '6 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
          store: store,
          name: 'Northwind GmbH'
        )
        eu_market(business_entity: eu_entity)
        us_entity.set_external_id('avalara', 'NORTHWINDUS')

        issue = described_class.setup_issues(store).sole
        expect(issue[:key]).to eq('company_code_missing')
        expect(issue[:label]).to eq('Europe sells as a business entity with no Avalara company code')
        expect(issue[:description]).to include('Settings → Business entities')
        expect(issue[:highlights]).to eq(['Europe'])
        # Tax is still calculated, so the admin offers it for review.
        expect(issue[:blocking]).to be(false)
      end

      it "reads a market that names no entity as the default entity's" do
        Spree::BusinessEntity.create!(
          registration_number: 'HRB 123456',
          address: Spree::Address.new(address1: '7 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
          store: store,
          name: 'Northwind GmbH'
        ).set_external_id('avalara', 'NORTHWINDDE')
        eu_market

        expect(described_class.setup_issues(store).sole[:label]).
          to eq('Americas and Europe sell as business entities with no Avalara company code')
      end

      it 'finds nothing once every entity has its code' do
        eu_entity = Spree::BusinessEntity.create!(
          registration_number: 'HRB 123456',
          address: Spree::Address.new(address1: '8 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
          store: store,
          name: 'Northwind GmbH'
        )
        eu_market(business_entity: eu_entity)
        us_entity.set_external_id('avalara', 'NORTHWINDUS')
        eu_entity.set_external_id('avalara', 'NORTHWINDDE')

        expect(described_class.setup_issues(store)).to eq([])
      end

      # Its tax never reaches Avalara, so its company needs no code there.
      it 'leaves out a market taxed by another engine' do
        eu_entity = Spree::BusinessEntity.create!(
          registration_number: 'HRB 123456',
          address: Spree::Address.new(address1: '9 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
          store: store,
          name: 'Northwind GmbH'
        )
        eu_market(business_entity: eu_entity, tax_provider: 'Spree::TaxProvider::Internal')
        us_entity.set_external_id('avalara', 'NORTHWINDUS')

        expect(described_class.setup_issues(store)).to eq([])
      end

      it 'reports it beside an incomplete ship-from address' do
        location(name: 'No street', address1: '')
        Spree::BusinessEntity.create!(
          registration_number: 'HRB 123456',
          address: Spree::Address.new(address1: '10 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
          store: store,
          name: 'Northwind GmbH'
        )

        expect(described_class.setup_issues(store).pluck(:key)).to eq(%w[origin_address_incomplete company_code_missing])
      end
    end
  end
end
