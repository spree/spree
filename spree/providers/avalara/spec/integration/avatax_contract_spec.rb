require 'spec_helper'

# What Avalara actually returns, played back from cassettes recorded against a
# sandbox account, so each claim is checked against a real response rather than
# a fixture somebody wrote. A missing cassette fails its example: VCR refuses the
# unrecorded request.
#
# Recording: see the README. Never hand-author a cassette.
RSpec.describe 'AvaTax API contract', :vcr do
  use_record_fixtures

  # Every recorded response echoes back the line number the recording sent, and
  # each of these cassettes was recorded against a line item that happened to be
  # id 1. VCR never matches on body, so the played-back number is fixed while the
  # item's is not: SQLite restarts its ids between examples, a real database does
  # not. The id is pinned rather than left to luck — a re-recording that lands on
  # a different one fails here loudly, which is the right place to notice.
  RECORDED_LINE_ITEM_ID = 1
  # The second line of the multi-line recording, pinned the same way.
  SECOND_RECORDED_LINE_ITEM_ID = 2

  def recorded_line_item(cart, **attributes)
    Spree::LineItem.create!(
      { id: RECORDED_LINE_ITEM_ID, cart: cart, variant: spree_variants(:shirt), quantity: 1, price: 100 }.merge(attributes)
    )
  end

  let(:credentials) do
    { preferred_account_number: ENV.fetch('AVATAX_ACCOUNT_NUMBER', 'recorded'),
      preferred_license_key: ENV.fetch('AVATAX_LICENSE_KEY', 'recorded'),
      preferred_company_code: ENV.fetch('AVATAX_COMPANY_CODE', 'AVALARA_COMPANY') }
  end
  let(:integration) do
    SpreeAvalara::Integration.create!(store: @default_store, **credentials).tap { |record| record.update_column(:active, true) }
  end
  let(:provider) { SpreeAvalara::TaxProvider.new }

  def us_cart(state: 'WA', zipcode: '98109', city: 'Seattle')
    address = Spree::Address.create!(
      first_name: 'John',
      last_name: 'Doe',
      address1: '1 Lovely Street',
      company: 'Company',
      address2: 'Northwest',
      phone: '555-555-0199',
      city: city,
      state_code: state,
      country_code: 'US',
      zipcode: zipcode
    )
    cart = spree_carts(:empty).tap { |cart| cart.update!(ship_address: address, bill_address: address) }
    recorded_line_item(cart)
    Spree::StockLocation.create!(
      name: 'Location 1',
      active: true,
      backorderable_default: true,
      propagate_all_variants: false,
      store: @default_store,
      default: true,
      country_code: 'US',
      state_code: 'CA',
      city: 'Irvine',
      zipcode: '92614',
      address1: '2000 Main Street'
    )
    cart.reload
  end

  describe 'ping' do
    # Deliberately not the integration above, which is active without having
    # connected — this example is about the real call.
    # About the ping alone: this cassette holds no company lookup, which the
    # company examples below record as part of the whole connection test.
    it 'reports an authenticated account', vcr: { cassette_name: 'ping/authenticated' } do
      connected = SpreeAvalara::Integration.new(store: @default_store, **credentials)
      allow(connected.client).to receive(:company_exists?).and_return(true)

      expect(connected.can_connect?).to be(true)
    end

    it 'reports a rejected key', vcr: { cassette_name: 'ping/unauthorized' } do
      rejected = SpreeAvalara::Integration.new(store: @default_store, **credentials, preferred_license_key: 'deliberately-wrong')

      expect(rejected.can_connect?).to be(false)
      expect(rejected.connection_error_message).to be_present
    end
  end

  describe 'the company code' do
    it 'connects when the account holds the company', vcr: { cassette_name: 'company/found' } do
      connected = SpreeAvalara::Integration.new(store: @default_store, **credentials)

      expect(connected.can_connect?).to be(true)
    end

    it 'refuses a company code the account does not hold', vcr: { cassette_name: 'company/not_found' } do
      mistyped = SpreeAvalara::Integration.new(store: @default_store, **credentials, preferred_company_code: 'NO_SUCH_COMPANY')

      expect(mistyped.can_connect?).to be(false)
      expect(mistyped.connection_error_message).to include('NO_SUCH_COMPANY')
    end
  end

  describe 'the tax code search' do
    before do
      Rails.cache.clear
      allow(SpreeAvalara::Integration).to receive(:active_for).and_return(integration)
    end

    it 'finds active codes by description', vcr: { cassette_name: 'tax_codes/search' } do
      codes = SpreeAvalara::TaxProvider.tax_codes(@default_store, query: 'clothing')

      expect(codes).not_to be_empty
      expect(codes).to all(include(code: a_string_matching(/\A\w+\z/), description: be_present))
      expect(codes.map { |code| code[:description] }).to include(a_string_matching(/clothing/i))
      # Every match, not the first page: business-to-consumer clothing (PC04…)
      # sorts after the business-to-business codes and was once cut off.
      expect(codes.map { |code| code[:code] }).to include(a_string_starting_with('PC04'))
    end
  end

  describe 'estimate' do
    # Two taxed lines of different worth, so a dropped line or tax written onto
    # the wrong line shows up as a wrong figure.
    it 'prices a US sale line by line', vcr: { cassette_name: 'estimate/us_multi_line' } do
      cart = us_cart(state: 'NY', zipcode: '10001', city: 'New York')
      second = Spree::LineItem.create!(
        variant: spree_variants(:shirt),
        quantity: 1,
        id: SECOND_RECORDED_LINE_ITEM_ID,
        cart: cart,
        order: nil,
        price: 40
      )
      first = cart.line_items.find(RECORDED_LINE_ITEM_ID)
      allow(SpreeAvalara::Integration).to receive(:active_for).and_return(integration)

      provider.estimate(cart.reload)

      rows = cart.tax_lines.reload.where(provider_id: 'avalara')
      tax_on = ->(line) { rows.select { |row| row.line_item_id == line.id }.sum(&:amount) }
      expect(rows.map(&:taxability_reason)).to all(be_in(Spree::TaxLine.taxability_reasons))
      expect(rows.map(&:country_code)).to all(eq('US'))
      # New York City's combined 8.875%, on each line's own amount.
      expect(tax_on.call(first)).to eq('8.88'.to_d)
      expect(tax_on.call(second)).to eq('3.55'.to_d)
      expect(rows.sum(&:amount)).to eq('12.43'.to_d)
    end

    it 'records a customer exemption Avalara applied',
       vcr: { cassette_name: 'estimate/exempt_entity_use_code' } do
      cart = us_cart
      allow(SpreeAvalara::Integration).to receive(:active_for).and_return(integration)
      exemption = Spree::TaxExemption.new(reason_code: 'RESALE', certificate_number: 'C-100')

      provider.estimate(cart, exemptions: [exemption])

      expect(cart.tax_lines.reload.map(&:taxability_reason)).to include('customer_exempt')
    end

    # The document-level example above cannot exercise the per-line keys, because
    # one order-wide claim goes on the document by design. This one carves a line
    # out so placement moves onto the line, and pins the certificate number
    # coming back — AvaTax ignores line keys it does not recognise without
    # complaining, so a wrong name here would silently drop the certificate.
    it 'records a per-line exemption with its certificate number',
       vcr: { cassette_name: 'estimate/exempt_per_line' } do
      cart = us_cart
      allow(SpreeAvalara::Integration).to receive(:active_for).and_return(integration)
      line = cart.line_items.first
      override = Spree::TaxExemption::ItemOverride.new(item_id: line.prefixed_id, exempt: true,
                                                       reason_code: 'RESALE')
      exemption = Spree::TaxExemption.new(reason_code: 'RESALE', certificate_number: 'C-100',
                                          item_overrides: [override])

      provider.estimate(cart, exemptions: [exemption])

      row = cart.tax_lines.reload.find_by(line_item_id: line.id)
      expect(row.taxability_reason).to eq('customer_exempt')
      expect(row.data['avalara']['exemptNo']).to eq('C-100')
    end

    # A Polish seller shipping into Germany, which is the shape that makes a
    # buyer registration mean anything: the recording account holds a Polish VAT
    # registration, so Avalara actually applies the intra-community rules rather
    # than accepting the field and ignoring it.
    #
    # The pair matters more than either half. A zero on its own is what a broken
    # call, a dropped line or an unrecognised key would all produce; it is only
    # evidence next to the same sale taxed at 23% with nothing changed but the
    # registration.
    def eu_cart
      market = Spree::Market.create!(
        countries: [Spree::Country.by_iso('FR')],
        name: 'Market 1',
        default_locale: 'en',
        store: @default_store,
        tax_inclusive: true,
        currency: 'PLN'
      )
      market.update!(country_codes: ['PL'])
      Spree::StockLocation.create!(
        name: 'Location 2',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        store: @default_store,
        default: true,
        country_code: 'PL',
        state_code: nil,
        city: 'Warszawa',
        zipcode: '00-838',
        address1: 'Prosta 51'
      )
      address = Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        company: 'Company',
        address2: 'Northwest',
        phone: '555-555-0199',
        country_code: 'DE',
        state_code: nil,
        city: 'Berlin',
        zipcode: '10117',
        address1: 'Unter den Linden 1'
      )
      # A store instance memoizes its markets' currencies — see the inclusive
      # example above.
      store = Spree::Store.find(@default_store.id)
      cart = spree_carts(:other_empty).tap { |cart| cart.update!(ship_address: address, bill_address: address, market: market, currency: 'PLN') }
      recorded_line_item(cart)
      cart.reload
    end

    it 'charges the seller\'s VAT to a consumer across an internal border',
       vcr: { cassette_name: 'estimate/eu_cross_border_consumer' } do
      cart = eu_cart
      allow(SpreeAvalara::Integration).to receive(:active_for).and_return(integration)

      provider.estimate(cart)

      row = cart.tax_lines.reload.sole
      expect(row.amount).to eq(18.70.to_d)
      expect(row.taxability_reason).to eq('standard_rated')
      # Poland's, not Germany's: the tax is owed where the supply was made, and
      # a row naming the destination would file the sale on the wrong return.
      expect(row.country_code).to eq('PL')
      expect(row.included).to be(true)
    end

    it 'zero-rates the same sale as an intra-community supply when the buyer is registered',
       vcr: { cassette_name: 'estimate/eu_intra_community_supply' } do
      cart = eu_cart
      allow(SpreeAvalara::Integration).to receive(:active_for).and_return(integration)
      identifier = Spree::TaxIdentifier.new(kind: 'eu_vat', value: 'DE136695976')
      sent = nil
      allow(integration.client).to receive(:create_transaction).and_wrap_original do |original, model|
        sent = model
        original.call(model)
      end

      provider.estimate(cart, tax_identifier: identifier)

      # The request, because a cassette is matched by method and URL and never
      # by body: a build that stopped sending the number would still be replayed
      # this zero-rated answer.
      expect(sent[:businessIdentificationNo]).to eq('DE136695976')

      row = cart.tax_lines.reload.sole
      expect(row.amount).to eq(0.to_d)
      # Not merely zero_rated: the regime is what an EU invoice cites, and it is
      # derived from the request because Avalara reports the zero rate without
      # saying which zero it is.
      expect(row.taxability_reason).to eq('intra_community_supply')
      expect(row.country_code).to eq('PL')
    end

    # The commonest zero-tax case, and the one the reason table originally got
    # wrong: the whole line reads exempt with no certificate behind it.
    it 'calls a destination with no nexus not_collecting',
       vcr: { cassette_name: 'estimate/no_nexus_destination' } do
      cart = us_cart(state: 'MT', zipcode: '59001', city: 'Absarokee')
      allow(SpreeAvalara::Integration).to receive(:active_for).and_return(integration)

      provider.estimate(cart)

      rows = cart.tax_lines.reload
      expect(rows.map(&:taxability_reason)).to include('not_collecting')
      expect(rows.map(&:taxability_reason)).not_to include('customer_exempt')
    end

    # A domestic Polish sale, because Poland is where the recording account
    # actually holds a VAT registration — so 23% comes back for real and the
    # arithmetic can be checked rather than a flag round-tripped against a zero.
    # Shipped from Warsaw deliberately: from the California warehouse the same
    # sale is an export, and an export is not taxed at 23%.
    it 'reports the VAT that is already inside a gross price',
       vcr: { cassette_name: 'estimate/pl_tax_inclusive' } do
      market = Spree::Market.create!(
        countries: [Spree::Country.by_iso('DE')],
        name: 'Market 2',
        default_locale: 'en',
        store: @default_store,
        tax_inclusive: true,
        currency: 'PLN'
      )
      market.update!(country_codes: ['PL'])
      address = Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        company: 'Company',
        address2: 'Northwest',
        phone: '555-555-0199',
        country_code: 'PL',
        state_code: nil,
        city: 'Warszawa',
        zipcode: '00-526',
        address1: 'Krucza 16'
      )
      Spree::StockLocation.create!(
        name: 'Location 3',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        store: @default_store,
        default: true,
        country_code: 'PL',
        state_code: nil,
        city: 'Warszawa',
        zipcode: '00-838',
        address1: 'Prosta 51'
      )
      # A store instance memoizes the currencies its markets support, and this
      # one was loaded before the Polish market existed — so the cart is built
      # against a freshly read store rather than a stale copy. Per-request in a
      # real app, which is why nothing outside a spec sees it.
      store = Spree::Store.find(@default_store.id)
      cart = Spree::Cart.create!(store: store, ship_address: address, bill_address: address, market: market, currency: 'PLN')
      recorded_line_item(cart)
      allow(SpreeAvalara::Integration).to receive(:active_for).and_return(integration)
      sent = nil
      allow(integration.client).to receive(:create_transaction).and_wrap_original do |original, model|
        sent = model
        original.call(model)
      end

      provider.estimate(cart.reload)

      # The request has to be asserted, not just the answer: VCR matches a
      # cassette by method and URL and never by body, so a sale that stopped
      # declaring itself gross would still be replayed this inclusive response
      # and every figure below would still line up.
      expect(sent[:lines].map { |line| line[:taxIncluded] }).to all(be(true))

      rows = cart.tax_lines.reload
      # Guards the claim against going vacuous if the estimate ever writes nothing.
      expect(rows).not_to be_empty
      expect(rows.map(&:included)).to all(be(true))
      expect(rows.map(&:country_code)).to all(eq('PL'))
      expect(rows.map(&:rate)).to all(eq(0.23.to_d))
      # 100.00 gross at 23% is 81.30 net carrying 18.70 of VAT. The tax being a
      # share of the price rather than an addition to it is the whole point of
      # an inclusive market, and it is what a 0%-rated destination could never
      # have shown.
      expect(rows.sum(&:amount)).to eq(18.70.to_d)
      expect(cart.reload.line_items.sum(&:pre_tax_amount)).to eq(81.30.to_d)
    end
  end

  describe 'the document lifecycle' do
    let(:destination) do
      Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '4 Lovely Street',
        company: 'Company',
        address2: 'Northwest',
        phone: '555-555-0199',
        city: 'New York',
        state_code: 'NY',
        country_code: 'US',
        zipcode: '10001'
      )
    end
    let(:order) do
      spree_orders(:empty).tap { |order| order.update!(completed_at: Time.current, ship_address: destination, bill_address: destination) }
    end
    let!(:sold) { Spree::LineItem.create!(variant: spree_variants(:shirt), quantity: 1, order: order, cart: nil, price: 100) }

    before do
      allow(SpreeAvalara::Integration).to receive(:active_for).and_return(integration)
      Spree::StockLocation.create!(
        name: 'Location 4',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        store: @default_store,
        default: true,
        country_code: 'US',
        state_code: 'CA',
        city: 'Irvine',
        zipcode: '92614',
        address1: '2000 Main Street'
      )
      # The void URL carries the document code, and VCR matches on the URI, so a
      # generated order number would never replay.
      order.update_column(:number, 'R-AVALARA-LIFECYCLE')
    end

    it 'files the sale', vcr: { cassette_name: 'commit/sales_invoice' } do
      provider.commit(order)

      expect(order.reload.metadata['avalara_transaction_id']).to be_present
    end

    # Completion is replayable, so the same code twice is success.
    it 'accepts a replayed filing', vcr: { cassette_name: 'commit/replayed' } do
      provider.commit(order)

      expect { provider.commit(order) }.not_to raise_error
    end

    it 'voids the document', vcr: { cassette_name: 'void/cancelled' } do
      provider.commit(order)

      expect { provider.void(order) }.not_to raise_error
    end

    it 'accepts voiding a document already voided', vcr: { cassette_name: 'void/already_voided' } do
      provider.commit(order)
      provider.void(order)

      expect { provider.void(order) }.not_to raise_error
    end
  end

  # Avalara ignores keys it does not recognise without erroring, so a bill-to
  # address is only shown accepted by the document coming back carrying it.
  describe 'the bill-to address' do
    let(:ship_to) do
      Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '5 Lovely Street',
        company: 'Company',
        address2: 'Northwest',
        phone: '555-555-0199',
        city: 'New York',
        state_code: 'NY',
        country_code: 'US',
        zipcode: '10001'
      )
    end
    let(:bill_to) do
      Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        company: 'Company',
        address2: 'Northwest',
        phone: '555-555-0199',
        city: 'Boston',
        state_code: 'MA',
        country_code: 'US',
        zipcode: '02108',
        address1: '24 Beacon Street'
      )
    end
    let(:order) do
      spree_orders(:empty).tap { |order| order.update!(completed_at: Time.current, ship_address: ship_to, bill_address: bill_to) }
    end

    before do
      allow(SpreeAvalara::Integration).to receive(:active_for).and_return(integration)
      Spree::StockLocation.create!(
        name: 'Location 5',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        store: @default_store,
        default: true,
        country_code: 'US',
        state_code: 'CA',
        city: 'Irvine',
        zipcode: '92614',
        address1: '2000 Main Street',
        admin_name: 'WH-IRVINE'
      )
      Spree::LineItem.create!(variant: spree_variants(:shirt), quantity: 1, order: order, cart: nil, price: 100)
      # A document of its own when recorded: refiling a committed code answers
      # with no document to read. VCR never matches on the body, so the replayed
      # code does not matter.
      order.update_column(:number, "R-AVALARA-BILL-TO-#{SecureRandom.hex(3).upcase}")
    end

    it 'files it with the sale', vcr: { cassette_name: 'commit/bill_to' } do
      filed = nil
      allow(integration.client).to receive(:create_or_adjust_transaction).and_wrap_original do |original, *args, **kwargs|
        filed = original.call(*args, **kwargs)
      end

      provider.commit(order)

      expect(filed['addresses'].map { |address| address['city'] }).to include('Boston')
      expect(filed['reportingLocationCode']).to eq('WH-IRVINE')
    end
  end

  describe 'refund' do
    let(:destination) do
      Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '7 Lovely Street',
        company: 'Company',
        address2: 'Northwest',
        phone: '555-555-0199',
        city: 'New York',
        state_code: 'NY',
        country_code: 'US',
        zipcode: '10001'
      )
    end
    # Sold well in the past, so the tax-date override has something to prove: a
    # credit taxed as of today would silently use today's rates.
    let(:sold_on) { Time.utc(2024, 1, 15, 12, 0, 0) }
    let(:order) do
      spree_orders(:empty).tap { |order| order.update!(completed_at: sold_on, ship_address: destination, bill_address: destination) }
    end
    let(:line_item) { Spree::LineItem.create!(variant: spree_variants(:shirt), order: order, cart: nil, price: 100, quantity: 2) }
    # One unit of the two back, with the 8.88 of New York tax the sale charged on it.
    let(:return_items) do
      [instance_double(Spree::ReturnLineItem, line_item: line_item, credited_quantity: 1,
                                              credited_worth: '108.88'.to_d, credited_tax_total: '8.88'.to_d)]
    end

    before do
      allow(SpreeAvalara::Integration).to receive(:active_for).and_return(integration)
      allow(SpreeAvalara).to receive(:post_sale_record).and_return(instance_double(Spree::Return, number: 'RET1'))
      Spree::StockLocation.create!(
        name: 'Location 6',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        store: @default_store,
        default: true,
        country_code: 'US',
        state_code: 'CA',
        city: 'Irvine',
        zipcode: '92614',
        address1: '2000 Main Street'
      )
      line_item.update_column(:pre_tax_amount, 200)
    end

    # The credits Avalara actually created. The gem swallows a duplicate refusal,
    # so a document code left behind by an earlier recording would pass for a
    # filed credit — hence this, and a fresh order number in every example.
    def filed_credits
      [].tap do |filed|
        allow(integration.client).to receive(:create_transaction).and_wrap_original do |original, model|
          original.call(model).tap { |credit| filed << credit }
        end
      end
    end

    it 'credits the returned line', vcr: { cassette_name: 'refund/return_invoice' } do
      order.update_column(:number, "R-RETURN-#{Time.now.to_i}")
      filed = filed_credits

      provider.refund(order, return_items)

      expect(filed.sole).to include('type' => 'ReturnInvoice')
    end

    # AvaTax ignores an override key it does not recognise without complaining,
    # so the only proof the override landed is the date it taxed the credit on.
    it 'taxes the credit as of the original sale', vcr: { cassette_name: 'refund/tax_date_override' } do
      order.update_column(:number, "R-TAXDATE-#{Time.now.to_i}")
      filed = filed_credits

      provider.refund(order, return_items)

      expect(filed.sole['lines'].map { |line| line['taxDate'] }).to all(eq('2024-01-15'))
    end

    # The credit carries the tax core gave back rather than a fresh quote, and
    # still classifies it as of the sale. Whether a line's tax-amount override
    # and the document's tax-date override combine is Avalara's to say.
    it 'credits exactly the tax given back, as of the original sale',
       vcr: { cassette_name: 'refund/tax_amount_override' } do
      order.update_column(:number, "R-TAXAMOUNT-#{Time.now.to_i}")
      filed = filed_credits

      provider.refund(order, return_items)

      expect(filed.sole['lines'].sole).to include('tax' => -8.88, 'taxDate' => '2024-01-15')
    end

    it 'accepts a replayed credit', vcr: { cassette_name: 'refund/duplicate' } do
      order.update_column(:number, "R-REPLAY-#{Time.now.to_i}")
      filed = filed_credits

      provider.refund(order, return_items)

      expect { provider.refund(order, return_items) }.not_to raise_error
      expect(filed.size).to eq(1)
    end
  end

  describe 'an exchange replacement' do
    # The quote echoes back the exchange line's prefixed id as recorded, so it
    # is pinned for the same reason as the line item above.
    RECORDED_EXCHANGE_LINE_ID = 1

    let(:exchange) do
      Spree::Exchange.create!(
        order: spree_orders(:shipped),
        store: @default_store,
        stock_location: spree_stock_locations(:warehouse),
        status: 'received',
        approved_at: 1.day.ago,
        received_at: Time.current,
        exchange_line_items: [Spree::ExchangeLineItem.new(
          id: RECORDED_EXCHANGE_LINE_ID,
          fulfillment_item: spree_fulfillment_items(:shipped),
          line_item: spree_line_items(:shipped),
          original_variant: spree_variants(:shipped_goods),
          new_variant: spree_variants(:cap),
          quantity: 1,
          received_quantity: 1
        )]
      )
    end
    let(:order) { exchange.order }
    let(:lines) { exchange.exchange_line_items.to_a }

    before do
      allow(SpreeAvalara::Integration).to receive(:active_for).and_return(integration)
      destination = Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '8 Lovely Street',
        company: 'Company',
        address2: 'Northwest',
        phone: '555-555-0199',
        city: 'New York',
        state_code: 'NY',
        country_code: 'US',
        zipcode: '10001'
      )
      order.update_columns(ship_address_id: destination.id, bill_address_id: destination.id,
                           number: "R-EXCHANGE-#{Time.now.to_i}")
      exchange.stock_location.update!(country_code: 'US', state_code: 'CA', city: 'Irvine',
                                      zipcode: '92614', address1: '2000 Main Street')
    end

    it 'quotes the replacement as a new sale', vcr: { cassette_name: 'exchange/replacement_quote' } do
      provider.estimate_replacement(order.reload, lines)

      expect(lines.first.tax_lines.charges.sole.amount).to be_positive
    end

    it 'files the replacement once it ships', vcr: { cassette_name: 'exchange/replacement_filed' } do
      expect { provider.commit_replacement(order.reload, lines) }.not_to raise_error
    end
  end

  describe 'address validation' do
    let(:service) { SpreeAvalara::Address::Validate.new }

    before { allow(SpreeAvalara::Integration).to receive(:active_for).and_return(integration) }

    it 'resolves a deliverable address', vcr: { cassette_name: 'address/resolved' } do
      address = Spree::Address.new(
        first_name: 'John',
        last_name: 'Doe',
        company: 'Company',
        address2: 'Northwest',
        phone: '555-555-0199',
        address1: '410 Terry Ave N',
        city: 'Seattle',
        state_code: 'WA',
        country_code: 'US',
        zipcode: '98109'
      )

      expect(service.call(address: address, store: @default_store)).to be_success
    end

    it 'refuses an address Avalara cannot place', vcr: { cassette_name: 'address/unresolved' } do
      address = Spree::Address.new(
        first_name: 'John',
        last_name: 'Doe',
        company: 'Company',
        address2: 'Northwest',
        phone: '555-555-0199',
        address1: 'Nowhere at all',
        city: 'Nowhere',
        state_code: 'WA',
        country_code: 'US',
        zipcode: '00000'
      )

      result = service.call(address: address, store: @default_store)

      expect(result).not_to be_success
      expect(result.error).not_to be_transport
    end
  end
end
