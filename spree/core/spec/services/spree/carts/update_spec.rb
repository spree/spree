require 'spec_helper'

module Spree
  RSpec.describe Carts::Update do
    use_record_fixtures

    let(:store) { spree_stores(:other) }
    let!(:store_stock_location) do
      create_stock_location(name: 'Location 1', propagate_all_variants: true, store: store).tap do |stock_location|
        spree_variants(:elsewhere, :other_elsewhere).each { |variant| stock_location.stock_level_or_create(variant) }
      end
    end
    let!(:store_delivery_method) { create_delivery_method(name: 'UPS Ground 1', store: store) }
    let(:user) { create_customer(email: 'customer1@example.com', store: store) }
    let(:cart) { create_cart }

    def create_cart(**attributes)
      Spree::Cart.create!(store: store, customer: user, currency: 'USD', **attributes).tap do |cart|
        cart.line_items.create!(variant: spree_variants(:elsewhere), quantity: 1, price: 10)
        cart.recalculate_totals!
      end
    end

    def create_berlin_address(**attributes)
      Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '1 Lovely Street',
        city: 'Berlin',
        country_code: 'DE',
        postal_code: '10115',
        phone: '555-555-0199',
        **attributes
      )
    end

    describe '#call' do
      subject { described_class.call(cart: cart, params: params) }

      # Swallowing this used to save the address and show a total with no tax,
      # so the customer only met the problem when they tried to pay — and met it
      # as an exception. A destination whose tax nobody could compute is not a
      # destination worth keeping.
      it 'refuses an address change when the tax engine cannot be reached' do
        address = Spree::Address.create!(
          first_name: 'John',
          last_name: 'Doe',
          address1: '1 Lovely Street',
          city: 'New York',
          company: 'Company',
          phone: '555-555-0199',
          state_code: 'NY',
          country_code: 'US',
          zipcode: '10001'
        )
        cart_under_test = cart
        provider = instance_double(Spree::TaxProvider::Internal)
        allow(provider).to receive(:estimate).
          and_raise(Spree::Tax::ProviderUnavailable.new('could not be reached'))
        allow_any_instance_of(Spree::Cart).to receive(:tax_provider).and_return(provider)

        result = described_class.call(cart: cart_under_test,
                                      params: { shipping_address_id: address.prefixed_id })

        expect(result).to be_failure
        expect(result.error.to_s).to include('Tax could not be calculated')
        # The API answers this code with 503, the status a client retries.
        expect(result.error.code).to eq('tax_provider_unavailable')
        expect(cart_under_test.reload.ship_address_id).not_to eq(address.id)
      end

      describe 'attributes an extension made writable' do
        around do |example|
          original = Spree::Cart.additional_permitted_attributes
          example.run
          Spree::Cart.additional_permitted_attributes = original
        end

        it 'assigns a column declared with Spree::Cart.additional_permitted_attributes' do
          Spree::Cart.additional_permitted_attributes += [:accept_marketing]

          result = described_class.call(cart: cart, params: { accept_marketing: true })

          expect(result).to be_success
          expect(cart.reload.accept_marketing).to be(true)
        end

        it 'leaves core fields to their own handling' do
          cart.update!(metadata: { 'source' => 'campaign' })
          Spree::Cart.additional_permitted_attributes += [:metadata]

          described_class.call(cart: cart, params: { metadata: { 'channel' => 'email' } })

          expect(cart.reload.metadata).to include('source' => 'campaign', 'channel' => 'email')
        end
      end

      describe 'updating email' do
        let(:params) { { email: 'new@example.com' } }

        it 'updates the cart email' do
          expect(subject).to be_success
          expect(cart.reload.email).to eq('new@example.com')
        end
      end

      describe 'updating the purchase company' do
        let(:first_company) { create_company_priced_at(7) }
        let(:second_company) { create_company_priced_at(13) }
        let(:variants) { spree_variants(:elsewhere, :other_elsewhere) }

        before do
          variants.each { |variant| variant.set_price('USD', 10) }
          [first_company, second_company]
          cart.line_items.create!(variant: spree_variants(:other_elsewhere), quantity: 1, price: 10)
          cart.recalculate_totals!
        end

        def create_company_priced_at(amount)
          company = Spree::Company.create!(name: "Company at #{amount}", store: store)
          Spree::CompanyMembership.create!(company: company, customer: user)
          price_list = create_price_list_for(company)
          variants.each { |variant| Spree::Price.create!(variant: variant, price_list: price_list, currency: 'USD', amount: amount) }
          company
        end

        def create_price_list_for(company)
          catalog = Spree::Catalog.create!(store: store, name: company.name, active: true)
          Spree::CatalogAssignment.create!(catalog: catalog, assignable: company)
          Spree::PriceList.create!(store: store, catalog: catalog, name: company.name, status: 'active')
        end

        def switch_to(company, **params)
          described_class.call(cart: cart, params: { company_id: company&.prefixed_id, **params })
        end

        def line_prices
          cart.reload.line_items.map(&:price)
        end

        it 'reprices every line when choosing, switching and clearing the company' do
          [[first_company, 7], [second_company, 13], [nil, 10]].each do |company, amount|
            expect(switch_to(company)).to be_success
            expect(cart.reload.company).to eq(company)
            expect(line_prices).to eq([amount, amount])
            expect(cart.item_total).to eq(amount * 2)
          end
        end

        it 'reprices every line when the same request changes one item' do
          result = switch_to(first_company, items: [{ variant_id: variants.first.prefixed_id, quantity: 2 }])

          expect(result).to be_success
          expect(line_prices).to eq([7, 7])
          expect(cart.line_items.map(&:quantity)).to contain_exactly(2, 1)
          expect(cart.total).to eq(21)
        end

        it 'does not rebuild delivery proposals for the unchanged company' do
          switch_to(first_company)

          expect(cart).not_to receive(:rebuild_fulfillments!)

          expect(switch_to(first_company)).to be_success
        end

        it 'gives the volume price of the new company for the quantity in the cart' do
          bulk_list = first_company.catalogs.first.price_list
          Spree::PriceRules::VolumeRule.create!(price_list: bulk_list, preferred_min_quantity: 5)
          cart.line_items.first.update!(quantity: 5)

          expect(switch_to(first_company)).to be_success
          expect(line_prices).to eq([7, 10])
        end

        it 'recomputes discounts and tax on the new prices' do
          promotion = Spree::Promotion.create!(store: store, name: 'Tenth off', kind: 'automatic', starts_at: 1.hour.ago)
          Spree::Promotion::Actions::CreateItemAdjustments.create!(
            promotion: promotion, calculator: Spree::Calculator::PercentOnLineItem.new(preferred_percent: 10)
          )
          tax_category = Spree::TaxCategory.create!(name: 'Goods', store: store)
          Spree::TaxRate.create!(name: 'US', store: store, amount: 0.1, tax_category: tax_category, country_code: cart.tax_country.iso)
          variants.each { |variant| variant.product.update!(tax_category: tax_category) }
          cart.reload.line_items.each(&:save!)
          Spree::PromotionHandler::Cart.new(cart).activate
          cart.recalculate_totals!
          expect(cart).to have_attributes(discount_total: -2, additional_tax_total: 1.8, total: 19.8)

          expect(switch_to(second_company)).to be_success

          expect(cart.reload).to have_attributes(discount_total: -2.6, additional_tax_total: 2.34, total: 25.74)
        end

        it 'applies an automatic promotion the new prices qualify for' do
          promotion = Spree::Promotion.create!(store: store, name: 'Over 25', kind: 'automatic', starts_at: 1.hour.ago)
          Spree::Promotion::Rules::ItemTotal.create!(
            promotion: promotion, preferred_operator_min: 'gte', preferred_operator_max: 'lte',
            preferred_amount_min: 25, preferred_amount_max: 100
          )
          Spree::Promotion::Actions::CreateItemAdjustments.create!(
            promotion: promotion, calculator: Spree::Calculator::FlatRate.new(preferred_amount: 1)
          )

          expect(switch_to(second_company)).to be_success
          expect(cart.reload.discount_total).to eq(-2)

          expect(switch_to(first_company)).to be_success
          expect(cart.reload.discount_total).to eq(0)
        end

        it 'judges a discount code sent with the company on the new prices' do
          promotion = Spree::Promotion.create!(store: store, name: 'Over 25', code: 'over25', starts_at: 1.hour.ago)
          Spree::Promotion::Rules::ItemTotal.create!(
            promotion: promotion, preferred_operator_min: 'gte', preferred_operator_max: 'lte',
            preferred_amount_min: 25, preferred_amount_max: 100
          )
          Spree::Promotion::Actions::CreateItemAdjustments.create!(
            promotion: promotion, calculator: Spree::Calculator::FlatRate.new(preferred_amount: 1)
          )

          expect(switch_to(second_company, discount_codes: ['over25'])).to be_success

          expect(cart.warnings).to be_empty
          expect(cart.reload.discount_total).to eq(-2)
        end

        it 'keeps the company, prices and totals when the cart cannot be recalculated' do
          allow_any_instance_of(Spree::PromotionHandler::Cart).to receive(:activate).and_raise(StandardError, 'refused')

          expect { expect(switch_to(first_company)).to be_failure }.
            not_to change { [cart.reload.company_id, line_prices, cart.total] }
        end

        # Sold only under the previous company's agreement.
        it 'removes a line the new buyer has no price for, with a warning' do
          switch_to(first_company)
          line_item = cart.line_items.find_by(variant: variants.first)
          line_item.variant.prices.base_prices.delete_all

          expect(switch_to(nil)).to be_success

          expect(cart.warnings).to match([a_hash_including(code: 'line_item_removed', line_item_id: line_item.prefixed_id)])
          expect(line_prices).to eq([10])
          expect(cart.total).to eq(10)
        end

        # The tax estimate still writes each line it taxes.
        it 'reads no more for a cart with more lines' do
          switch_to(first_company)
          with_two_lines = reads_when_switching_to(second_company)
          %i[shirt mug hoodie].each { |name| cart.line_items.create!(variant: spree_products(name).default_variant, quantity: 1, price: 10) }
          switch_to(first_company)

          expect(reads_when_switching_to(second_company)).to be_within(2).of(with_two_lines)
        end

        def reads_when_switching_to(company)
          reads = 0
          count = ->(*, payload) { reads += 1 if payload[:sql].start_with?('SELECT') && !payload[:cached] && payload[:name] != 'SCHEMA' }
          ActiveSupport::Notifications.subscribed(count, 'sql.active_record') { switch_to(company) }
          reads
        end

        context 'with a delivery chosen' do
          let(:cart) { create_cart(email: user.email, ship_address: create_address(address1: '6 Lovely Street', owner: user)) }
          let(:express) do
            create_delivery_method(name: 'Express', store: store).tap { |method| method.calculator.update!(preferred_amount: 15) }
          end

          before do
            express
            cart.recalculate_for_address_change!
            cart.fulfillments.each do |fulfillment|
              fulfillment.selected_delivery_rate_id = fulfillment.delivery_rates.find_by!(delivery_method: express).id
            end
            cart.reload
          end

          def chosen_methods
            cart.reload.fulfillments.map { |fulfillment| fulfillment.selected_delivery_rate.delivery_method }
          end

          it 'keeps the choice while it is still offered' do
            expect(switch_to(first_company)).to be_success

            expect(chosen_methods).to eq([express])
            expect(cart.delivery_total).to eq(15)
            expect(cart.total).to eq(14 + 15)
          end

          it 'keeps the pickup point' do
            point = { 'external_id' => 'locker-1', 'name' => 'Locker 1' }
            cart.fulfillments.first.update_columns(pickup_point_data: point)

            expect(switch_to(first_company)).to be_success
            expect(cart.reload.fulfillments.first.pickup_point_data).to eq(point)
          end

          it 'drops the pickup point when the same request chooses another method and changes an item' do
            fulfillment = cart.fulfillments.first
            fulfillment.update_columns(pickup_point_data: { 'external_id' => 'locker-1' })
            other_rate = fulfillment.delivery_rates.where.not(delivery_method: express).first

            result = described_class.call(cart: cart, params: {
              fulfillments: [{ id: fulfillment.prefixed_id, selected_delivery_rate_id: other_rate.prefixed_id }],
              items: [{ variant_id: variants.first.prefixed_id, quantity: 2 }]
            })

            expect(result).to be_success
            expect(chosen_methods).to eq([other_rate.delivery_method])
            expect(cart.fulfillments.first.pickup_point_data).to be_nil
          end

          it 'stops offering a method the company cannot use' do
            Spree::DeliveryMethodRules::CompanyRule.create!(delivery_method: express, preferred_company_orders_only: false)

            expect(switch_to(first_company)).to be_success
            expect(chosen_methods).to eq([store_delivery_method])
            expect(cart.delivery_total).to eq(10)
          end

          it 'drops the choice when the same request ships the cart elsewhere' do
            elsewhere = create_address(address1: '9 Other Street', owner: user)

            expect(switch_to(first_company, shipping_address_id: elsewhere.prefixed_id)).to be_success
            expect(chosen_methods).to eq([store_delivery_method])
          end

          it 'takes off store credit sized for the old total, as a change of items does' do
            Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit', store: store)
            create_store_credit(customer: user, amount: 150, store: store)
            cart.add_store_credit_payments

            expect(switch_to(first_company)).to be_success
            expect(cart.reload.payments).to be_empty
          end

          # The first origin's shelf is promised to another checkout, so the
          # cart's own hold at the second is the one to keep.
          it 'keeps its own holds and leaves those of other checkouts alone' do
            stub_store_preferences(store, stock_reservations_enabled: true)
            second_origin = create_stock_location(name: 'Location 2', store: store, backorderable_default: false)
            other_cart = Spree::Cart.create!(store: store, currency: 'USD')
            cart.line_items.each do |line_item|
              first_level, second_level = [store_stock_location, second_origin].map do |location|
                location.stock_level_or_create(line_item.variant).tap do |level|
                  level.update!(backorderable: false)
                  level.set_count_on_hand(1)
                end
              end
              other_line = other_cart.line_items.create!(variant: line_item.variant, quantity: 1, price: 10)
              { other_line => first_level, line_item => second_level }.each do |line, level|
                Spree::StockReservation.create!(cart: line.cart, line_item: line, stock_level: level, quantity: 1, expires_at: 5.minutes.from_now)
              end
            end
            holds = Spree::StockReservation.order(:id).pluck(:id, :stock_level_id, :quantity)

            expect(switch_to(first_company)).to be_success

            expect(Spree::StockReservation.order(:id).pluck(:id, :stock_level_id, :quantity)).to eq(holds)
            expect(cart.reload.fulfillments.map(&:stock_location)).to eq([second_origin])
            expect(line_prices).to eq([7, 7])
          end
        end

        context 'when the pricing provider is down' do
          let(:provider) do
            Class.new(Spree::PricingProvider::Base) do
              def self.key = 'company_contract'
              def price_for(_context) = raise(Timeout::Error)
            end
          end

          before { Spree.pricing_providers << provider }
          after { Spree.pricing_providers.delete(provider) }

          it 'rolls the company change back when prices cannot be confirmed' do
            stub_store_preferences(store, pricing_provider: 'company_contract')

            expect(switch_to(first_company)).to be_failure
            expect(cart.company_id).to be_nil
            expect(cart.reload.company_id).to be_nil
            expect(line_prices).to eq([10, 10])
          end

          it 'refuses the change rather than remove a line only the provider can price' do
            stub_store_preferences(store, pricing_provider: 'company_contract', pricing_provider_failure_policy: 'fallback')
            Spree::Price.where(variant: variants.first).delete_all

            expect(switch_to(first_company)).to be_failure
            expect(cart.reload.company_id).to be_nil
            expect(line_prices).to eq([10, 10])
          end
        end
      end

      describe 'updating customer_note' do
        let(:params) { { customer_note: 'Leave at the door' } }

        it 'updates the customer note' do
          expect(subject).to be_success
          expect(cart.reload.customer_note).to eq('Leave at the door')
        end

        context 'when clearing customer_note' do
          let(:cart) { create_cart(customer_note: 'Existing instructions') }

          it 'clears with empty string' do
            result = described_class.call(cart: cart, params: { customer_note: '' })
            expect(result).to be_success
            expect(cart.reload.customer_note).to eq('')
          end

          it 'clears with nil' do
            result = described_class.call(cart: cart, params: { customer_note: nil })
            expect(result).to be_success
            expect(cart.reload.customer_note).to be_nil
          end
        end
      end

      describe 'updating preferred_stock_location_id (pickup selection)' do
        let(:pickup_location) { create_stock_location(name: 'Location 2', pickup_enabled: true, store: store) }

        it 'resolves a prefixed id against the store pickup-enabled locations' do
          result = described_class.call(cart: cart, params: { preferred_stock_location_id: pickup_location.prefixed_id })

          expect(result).to be_success
          expect(cart.reload.preferred_stock_location_id).to eq(pickup_location.id)
          expect(cart.preferred_stock_location).to eq(pickup_location)
        end

        it 'accepts a raw id' do
          result = described_class.call(cart: cart, params: { preferred_stock_location_id: pickup_location.id })

          expect(result).to be_success
          expect(cart.reload.preferred_stock_location_id).to eq(pickup_location.id)
        end

        it 'clears the selection on blank' do
          cart.preferred_stock_location_id = pickup_location.id
          cart.save!

          result = described_class.call(cart: cart, params: { preferred_stock_location_id: '' })

          expect(result).to be_success
          expect(cart.reload.preferred_stock_location_id).to be_nil
        end

        it 'rejects a location that is not pickup-enabled' do
          not_pickup = create_stock_location(name: 'Location 3', pickup_enabled: false)

          expect {
            described_class.call(cart: cart, params: { preferred_stock_location_id: not_pickup.prefixed_id })
          }.to raise_error(ActiveRecord::RecordNotFound)
        end

        it 'rejects a pickup location belonging to another store' do
          other_store_location = create_stock_location(name: 'Location 4', pickup_enabled: true, store: @default_store)

          expect {
            described_class.call(cart: cart, params: { preferred_stock_location_id: other_store_location.prefixed_id })
          }.to raise_error(ActiveRecord::RecordNotFound)
        end

        it 'rebuilds delivery proposals when the pickup intent changes' do
          expect(cart).to receive(:recalculate_for_address_change!)

          described_class.call(cart: cart, params: { preferred_stock_location_id: pickup_location.prefixed_id })
        end

        # Processing items reloads the cart, which forgets what the save changed.
        it 'rebuilds delivery proposals when the pickup intent arrives with items' do
          expect(cart).to receive(:recalculate_for_address_change!).with(keep_selection: false)

          described_class.call(cart: cart, params: {
            preferred_stock_location_id: pickup_location.prefixed_id,
            items: [{ variant_id: cart.line_items.first.variant.prefixed_id, quantity: 2 }]
          })
        end

        it 'rebuilds delivery proposals when the pickup intent is cleared' do
          cart.update!(preferred_stock_location_id: pickup_location.id)

          expect(cart).to receive(:recalculate_for_address_change!)

          described_class.call(cart: cart, params: { preferred_stock_location_id: '' })
        end

        it 'does not rebuild proposals when the same location is sent again' do
          cart.update!(preferred_stock_location_id: pickup_location.id)

          expect(cart).not_to receive(:recalculate_for_address_change!)

          described_class.call(cart: cart, params: { preferred_stock_location_id: pickup_location.prefixed_id })
        end

        it 'builds collectable pickup proposals for a cart with no shipping address' do
          create_delivery_method(
            name: 'Store pickup 1',
            fulfillment_provider: 'Spree::FulfillmentProvider::Pickup',
            calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 0),
            store: store
          )
          # Ship-to-store counter: stock ships from the warehouse to the
          # counter, so the warehouse-sourced package is collectable.
          pickup_location.update!(pickup_stock_policy: 'any')
          no_address_cart = create_cart(ship_address: nil)

          result = described_class.call(
            cart: no_address_cart,
            params: { email: 'pickup@example.com', preferred_stock_location_id: pickup_location.prefixed_id }
          )

          expect(result).to be_success
          fulfillments = result.value.reload.fulfillments
          expect(fulfillments).to be_present
          expect(fulfillments.flat_map(&:delivery_rates).map(&:delivery_method)).to all(be_pickup)
        end
      end

      describe 'updating currency' do
        context 'with supported currency' do
          let(:params) { { currency: 'EUR' } }

          it 'updates the currency' do
            expect(subject).to be_success
            expect(cart.reload.currency).to eq('EUR')
          end

          it 'is case-insensitive' do
            result = described_class.call(cart: cart, params: { currency: 'eur' })
            expect(result).to be_success
            expect(cart.reload.currency).to eq('EUR')
          end
        end

        context 'with unsupported currency' do
          let(:params) { { currency: 'JPY' } }

          it 'returns failure' do
            expect(subject).to be_failure
          end

          it 'does not change the currency' do
            subject
            expect(cart.reload.currency).to eq('USD')
          end
        end

        context 'auto-switches market to match currency' do
          let(:us_country) { Spree::Country.by_iso('US') }
          let(:de_country) { Spree::Country.by_iso('DE') }
          let!(:us_market) { store.default_market }
          let!(:eu_market) do
            create_market(
              name: 'Europe',
              currency: 'EUR',
              default_locale: 'de',
              tax_inclusive: true,
              store: store,
              countries: [de_country]
            )
          end
          let(:cart) { create_cart(market: us_market) }

          it 'switches market when currency changes' do
            result = described_class.call(cart: cart, params: { currency: 'EUR' })

            expect(result).to be_success
            expect(cart.reload.currency).to eq('EUR')
            expect(cart.market).to eq(eu_market)
          end

          it 'does not switch market when currency matches current market' do
            result = described_class.call(cart: cart, params: { currency: 'USD' })

            expect(result).to be_success
            expect(cart.reload.market).to eq(us_market)
          end

          it 'does not switch market when market_id is explicitly provided' do
            result = described_class.call(cart: cart, params: { currency: 'EUR', market_id: us_market.prefixed_id })

            expect(result).to be_success
            expect(cart.reload.market).to eq(us_market)
          end

          it 'clears a shipping address the new market does not sell to' do
            us_address = create_address(
              address1: '2 Lovely Street',
              country_code: us_country.iso,
              state_code: Spree::State.resolve('US', 'NY').abbr
            )
            cart.update!(ship_address: us_address, email: 'buyer@example.com')

            result = described_class.call(cart: cart, params: { currency: 'EUR' })

            expect(result).to be_success
            expect(cart.reload.market).to eq(eu_market)
            expect(cart.ship_address).to be_nil
          end

          it 'keeps the current market when no market exists for the currency' do
            # GBP is store-supported via the legacy column; without a GBP
            # market the cart keeps its current market.
            result = described_class.call(cart: cart, params: { currency: 'GBP' })

            expect(result).to be_success
            expect(cart.reload.currency).to eq('GBP')
            expect(cart.market).to eq(us_market)
          end
        end
      end

      describe 'updating market' do
        let(:us_country) { Spree::Country.by_iso('US') }
        let(:de_country) { Spree::Country.by_iso('DE') }
        # The store's bootstrap market already owns the US country.
        let!(:us_market) { store.default_market }
        let!(:eu_market) do
          create_market(
            name: 'Europe',
            currency: 'EUR',
            default_locale: 'de',
            tax_inclusive: true,
            store: store,
            countries: [de_country]
          )
        end

        context 'with valid market_id' do
          let(:params) { { market_id: eu_market.prefixed_id } }

          it 'updates the market' do
            expect(subject).to be_success
            expect(cart.reload.market).to eq(eu_market)
          end
        end

        context 'with invalid market_id' do
          let(:params) { { market_id: 'mkt_invalid' } }

          it 'raises RecordNotFound' do
            expect { subject }.to raise_error(ActiveRecord::RecordNotFound)
          end
        end

        context 'when shipping address country is not in the new market' do
          let!(:us_state) { Spree::State.resolve(us_country.iso, 'NY') }
          let(:us_address) do
            create_address(address1: '3 Lovely Street', country_code: us_country.iso, state_code: us_state.abbr)
          end
          let(:cart) { create_cart(market: us_market, ship_address: us_address, email: 'buyer@example.com') }
          let(:params) { { market_id: eu_market.prefixed_id } }

          it 'clears the shipping address' do
            expect(cart.ship_address).to be_present
            expect(subject).to be_success
            expect(cart.reload.ship_address).to be_nil
          end

          it 'drops delivery proposals built for the cleared address' do
            cart.rebuild_fulfillments!
            expect(cart.fulfillments).to be_present
            expect(subject).to be_success
            expect(cart.reload.fulfillments).to be_empty
          end
        end

        context 'when shipping address country is in the new market' do
          let(:de_address) { create_berlin_address }
          let(:cart) { create_cart(market: us_market, ship_address: de_address) }
          let(:params) { { market_id: eu_market.prefixed_id } }

          it 'keeps the shipping address' do
            expect(subject).to be_success
            expect(cart.reload.ship_address).to eq(de_address)
          end
        end
      end

      # What a market may buy is decided per market, so an address in another
      # market's country would deliver a product where it is not sold.
      describe 'a shipping address outside the market' do
        let(:de_country) { Spree::Country.by_iso('DE') }
        let!(:us_market) { store.default_market }
        let!(:eu_market) do
          create_market(
            name: 'Europe',
            currency: 'EUR',
            default_locale: 'de',
            tax_inclusive: true,
            store: store,
            countries: [de_country]
          )
        end
        let(:cart) { create_cart(market: us_market) }
        let(:german_address) do
          { first_name: 'Anna', last_name: 'Schmidt', address1: 'Unter den Linden 1', city: 'Berlin',
            postal_code: '10117', country_code: 'DE', phone: '555-1234' }
        end

        it 'refuses a typed address and keeps nothing of it' do
          result = nil

          expect { result = described_class.call(cart: cart, params: { shipping_address: german_address }) }.
            not_to change(Spree::Address, :count)

          expect(result).to be_failure
          expect(result.error.code).to eq('ship_address_outside_market')
          expect(result.error.to_s).to include('Germany')
          expect(cart.reload.ship_address).to be_nil
          expect(user.reload.ship_address).to be_nil
        end

        it 'refuses a saved address' do
          saved = create_berlin_address(owner: user)

          result = described_class.call(cart: cart, params: { shipping_address_id: saved.prefixed_id })

          expect(result).to be_failure
          expect(result.error.code).to eq('ship_address_outside_market')
          expect(cart.reload.ship_address).to be_nil
        end

        it 'leaves a country code it does not know to the address validation' do
          result = described_class.call(cart: cart, params: { shipping_address: german_address.merge(country_code: 'ZZ') })

          expect(result).to be_failure
          expect(result.error.to_s).to include('country code is invalid')
        end

        it 'accepts it when the same request moves the cart to that market' do
          result = described_class.call(cart: cart, params: { market_id: eu_market.prefixed_id, shipping_address: german_address })

          expect(result).to be_success
          expect(cart.reload.market).to eq(eu_market)
          expect(cart.ship_address.country_code).to eq('DE')
        end

        it "accepts it when the same request switches to that market's currency" do
          result = described_class.call(cart: cart, params: { currency: 'EUR', shipping_address: german_address })

          expect(result).to be_success
          expect(cart.reload.market).to eq(eu_market)
          expect(cart.ship_address.country_code).to eq('DE')
        end

        it "moves a cart priced in another market's currency to that market" do
          cart.update_columns(currency: 'EUR')

          result = described_class.call(cart: cart, params: { currency: 'EUR', shipping_address: german_address })

          expect(result).to be_success
          expect(cart.reload.market).to eq(eu_market)
          expect(cart.ship_address.country_code).to eq('DE')
        end

        # Its checkout requirements name the address; refusing every other
        # edit would leave the buyer unable to fix it.
        it 'still updates a cart that already holds one' do
          cart.update_columns(ship_address_id: create_berlin_address.id)

          result = described_class.call(cart: cart, params: { customer_note: 'Leave at the door' })

          expect(result).to be_success
          expect(cart.reload.customer_note).to eq('Leave at the door')
        end

        it 'does not fill in a saved default from another market' do
          user.update!(ship_address: create_berlin_address(owner: user))

          result = described_class.call(cart: cart, params: { email: 'buyer@example.com' })

          expect(result).to be_success
          expect(cart.reload.ship_address).to be_nil
        end
      end

      describe 'choosing deliveries' do
        let!(:standard) { create_priced_delivery_method('Standard', 5) }
        let!(:express) { create_priced_delivery_method('Express', 15) }
        let(:cart) { create_cart(email: 'buyer@example.com', ship_address: create_address(address1: '6 Lovely Street', owner: user)) }
        let(:fulfillment) { cart.fulfillments.first }
        let(:params) { { fulfillments: [choice_of(express)] } }

        before { cart.recalculate_for_address_change! }

        def create_priced_delivery_method(name, amount)
          create_delivery_method(name: name, store: store).tap { |method| method.calculator.update!(preferred_amount: amount) }
        end

        def choice_of(delivery_method)
          rate = fulfillment.delivery_rates.find_by!(delivery_method: delivery_method)
          { id: fulfillment.prefixed_id, selected_delivery_rate_id: rate.prefixed_id }
        end

        def chosen_methods
          cart.reload.fulfillments.map { |parcel| parcel.selected_delivery_rate.delivery_method }
        end

        it 'selects the rate and charges for it' do
          expect(subject).to be_success

          expect(chosen_methods).to eq([express])
          expect(cart.delivery_total).to eq(15)
          expect(cart.total).to eq(cart.item_total + 15 + cart.adjustment_total)
        end

        it 'keeps the choice when the same request changes the items' do
          result = described_class.call(
            cart: cart,
            params: params.merge(items: [{ variant_id: cart.line_items.first.variant.prefixed_id, quantity: 3 }])
          )

          expect(result).to be_success
          expect(chosen_methods).to eq([express])
          expect(cart.line_items.first.quantity).to eq(3)
        end

        it 'starts from the default rate when the same request ships the cart elsewhere' do
          elsewhere = create_address(address1: '7 Lovely Street', owner: user)

          expect(described_class.call(cart: cart, params: params.merge(shipping_address_id: elsewhere.prefixed_id))).to be_success
          expect(chosen_methods).to eq([standard])
        end

        it 'refuses a rate the cart does not have, and saves nothing else' do
          result = described_class.call(
            cart: cart,
            params: { customer_note: 'Ring twice', fulfillments: [choice_of(express).merge(selected_delivery_rate_id: 'dr_unknown')] }
          )

          expect(result).to be_failure
          expect(result.error.value.details[:fulfillments]).to include(a_hash_including(error: :delivery_rate_unavailable))
          expect(chosen_methods).to eq([standard])
          expect(cart.customer_note).to be_blank
        end

        it 'refuses an unknown rate even when a later choice for the same fulfillment is valid' do
          choices = [choice_of(express).merge(selected_delivery_rate_id: 'dr_unknown'), choice_of(express)]

          expect(described_class.call(cart: cart, params: { fulfillments: choices })).to be_failure
          expect(chosen_methods).to eq([standard])
        end

        it "refuses another cart's fulfillment" do
          other = create_cart(customer: nil, ship_address: create_address(address1: '8 Lovely Street'))
          other.recalculate_for_address_change!
          foreign = other.fulfillments.first
          rate = foreign.delivery_rates.find_by!(delivery_method: express)

          result = described_class.call(
            cart: cart,
            params: { fulfillments: [{ id: foreign.prefixed_id, selected_delivery_rate_id: rate.prefixed_id }] }
          )

          expect(result).to be_failure
          expect(foreign.reload.selected_delivery_rate.delivery_method).to eq(standard)
        end
      end

      describe 'updating addresses' do
        let(:country) { Spree::Country.by_iso('US') }
        let!(:state) { Spree::State.resolve(country.iso, 'NY') }

        shared_examples 'address update' do |address_type|
          let(:address_key) { address_type }
          let(:address_id_key) { :"#{address_type}_id" }

          context 'with new address attributes' do
            let(:params) do
              {
                address_key => {
                  first_name: 'John',
                  last_name: 'Doe',
                  address1: '123 Main St',
                  city: 'New York',
                  postal_code: '10001',
                  country_code: 'US',
                  state_abbr: 'NY',
                  phone: '555-1234'
                }
              }
            end

            it 'creates a new address' do
              expect(subject).to be_success
              address = cart.reload.public_send(address_key)
              expect(address.first_name).to eq('John')
              expect(address.last_name).to eq('Doe')
              expect(address.address1).to eq('123 Main St')
              expect(address.city).to eq('New York')
              expect(address.postal_code).to eq('10001')
              expect(address.country.iso).to eq('US')
              expect(address.state.abbr).to eq('NY')
            end

            context 'when the cart is fully covered by store credit payment' do
              before do
                cart.payments.create!(
                  payment_method: Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit', store: store),
                  source: create_store_credit(customer: user, amount: 150, store: store),
                  amount: cart.total
                )
              end

              it 'does not auto-complete the cart' do
                expect(subject).to be_success
                expect(cart.reload.completed?).to be(false)
              end
            end
          end

          context 'with existing address by nested id' do
            let(:existing_address) { create_address(address1: '4 Lovely Street', owner: user) }
            let(:params) { { address_key => { id: existing_address.prefixed_id } } }

            it 'uses the existing address' do
              expect(subject).to be_success
              expect(cart.reload.public_send(address_id_key)).to eq(existing_address.id)
            end
          end

          context 'with top-level address_id parameter' do
            let(:existing_address) { create_address(address1: '5 Lovely Street', owner: user) }
            let(:params) { { address_id_key => existing_address.prefixed_id } }

            it 'uses the existing address' do
              expect(subject).to be_success
              expect(cart.reload.public_send(address_id_key)).to eq(existing_address.id)
            end
          end
        end

        describe 'shipping_address' do
          include_examples 'address update', :shipping_address

          describe 'delivery proposals' do
            let(:params) do
              {
                shipping_address: {
                  first_name: 'John', last_name: 'Doe',
                  address1: '123 Main St', city: 'New York',
                  postal_code: '10001', country_code: 'US', state_abbr: 'NY',
                  phone: '555-1234'
                }
              }
            end

            context 'when the cart is already mid-checkout' do
              let(:cart) do
                create_cart(email: 'buyer@example.com', ship_address: create_address(
                  address1: '6 Lovely Street',
                  owner: user
                ))
              end

              it 'rebuilds delivery proposals for the new address' do
                expect(subject).to be_success
                expect(cart.reload.fulfillments).to be_present
              end
            end

            context 'when the cart is still in the shopping phase' do
              it 'builds delivery proposals once the address arrives' do
                expect(subject).to be_success
                expect(cart.reload.fulfillments).to be_present
              end
            end

            # A guest's edit updates the address row in place, so only the
            # fields a quote reads can tell a new destination from a correction.
            context 'when a guest who chose a rate edits the address' do
              let!(:standard) do
                create_delivery_method(
                  name: 'Standard',
                  store: store
                ).tap { |method| method.calculator.update!(preferred_amount: 5) }
              end
              let!(:express) do
                create_delivery_method(
                  name: 'Express',
                  store: store
                ).tap { |method| method.calculator.update!(preferred_amount: 15) }
              end
              let(:cart) do
                create_cart(
                  customer: nil,
                  email: 'guest@example.com',
                  ship_address: create_address(
                    address1: '7 Lovely Street',
                    country_code: country.iso,
                    state_code: state.abbr
                  ),
                  bill_address: create_address(
                    address1: '8 Lovely Street',
                    country_code: country.iso,
                    state_code: state.abbr
                  )
                )
              end
              let(:edited_address) do
                cart.ship_address.attributes.slice(*%w[first_name last_name address1 city postal_code country_code state_code phone]).symbolize_keys
              end

              before do
                cart.recalculate_for_address_change!
                fulfillment = cart.fulfillments.reload.first
                fulfillment.selected_delivery_rate_id = fulfillment.delivery_rates.find_by!(delivery_method: express).id
                cart.reload
              end

              context 'with only the phone number corrected' do
                let(:params) { { shipping_address: edited_address.merge(phone: '555-0000') } }

                it 'keeps the chosen rate' do
                  address_id = cart.ship_address_id

                  expect(subject).to be_success

                  cart.reload
                  expect(cart.ship_address_id).to eq(address_id)
                  expect(cart.fulfillments.first.selected_delivery_rate.delivery_method).to eq(express)
                  expect(cart.delivery_total).to eq(15)
                end
              end

              context 'with the street changed' do
                let(:params) { { shipping_address: edited_address.merge(address1: '5 Edited Way') } }

                it 'starts from the default rate' do
                  address_id = cart.ship_address_id

                  expect(subject).to be_success

                  cart.reload
                  expect(cart.ship_address_id).to eq(address_id)
                  expect(cart.fulfillments.first.selected_delivery_rate.delivery_method).to eq(standard)
                  expect(cart.delivery_total).to eq(5)
                end
              end

              context 'with the street changed and an item added in the same request' do
                let(:params) do
                  {
                    shipping_address: edited_address.merge(address1: '5 Edited Way'),
                    items: [{ variant_id: cart.line_items.first.variant.prefixed_id, quantity: 2 }]
                  }
                end

                it 'starts from the default rate' do
                  expect(subject).to be_success

                  cart.reload
                  expect(cart.line_items.first.quantity).to eq(2)
                  expect(cart.fulfillments.first.selected_delivery_rate.delivery_method).to eq(standard)
                  expect(cart.delivery_total).to eq(5)
                end
              end
            end
          end

          context 'with top-level shipping_address_id' do
            let(:existing_address) { create_address(address1: '9 Lovely Street', owner: user) }
            let(:params) { { shipping_address_id: existing_address.prefixed_id } }

            it 'recalculates when shipping address is picked by id' do
              expect(cart).to receive(:recalculate_for_address_change!)

              expect(subject).to be_success
              expect(cart.reload.ship_address_id).to eq(existing_address.id)
            end
          end

          context 'with an address from the company book' do
            let(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }
            let(:division) { Spree::Company.create!(name: 'Acme Corp 2', store: store, kind: 'division', parent: company) }
            let(:company_address) do
              Spree::Address.create!(
                address1: '10 Lovely Street',
                city: 'New York',
                country_code: 'US',
                state_code: 'NY',
                postal_code: '10118',
                company: 'Company',
                phone: '555-555-0199',
                label: 'Site 10',
                owner: company
              )
            end

            before { Spree::CompanyMembership.create!(company: company, customer: user) }

            it 'accepts a site of the company the cart is for' do
              result = described_class.call(
                cart: cart,
                params: { company_id: company.prefixed_id, shipping_address_id: company_address.prefixed_id }
              )

              expect(result).to be_success
              expect(cart.reload.ship_address_id).to eq(company_address.id)
            end

            it 'accepts a site the purchase node inherits from its parent' do
              Spree::CompanyMembership.create!(company: division, customer: user)

              result = described_class.call(
                cart: cart,
                params: { company_id: division.prefixed_id, shipping_address_id: company_address.prefixed_id }
              )

              expect(result).to be_success
              expect(cart.reload.ship_address_id).to eq(company_address.id)
            end

            it 'refuses the book of a company the buyer has no standing over' do
              outsider_address = Spree::Address.create!(
                address1: '11 Lovely Street',
                city: 'New York',
                country_code: 'US',
                state_code: 'NY',
                postal_code: '10118',
                company: 'Company',
                phone: '555-555-0199',
                label: 'Site 11',
                owner: Spree::Company.create!(name: 'Acme Corp 3', store: store)
              )

              result = described_class.call(cart: cart, params: { shipping_address_id: outsider_address.prefixed_id })

              expect(result).to be_success
              expect(cart.reload.ship_address_id).to be_nil
            end
          end
        end

        describe 'billing_address' do
          include_examples 'address update', :billing_address

          context 'with top-level billing_address_id' do
            let(:existing_bill) { create_address(address1: '12 Lovely Street', owner: user) }
            let(:other_bill) { create_address(address1: '13 Lovely Street', owner: user) }
            let(:cart) { create_cart(bill_address: existing_bill) }

            context 'when tax is computed from the billing address' do
              before { stub_store_preferences(store, tax_using_ship_address: false) }

              it 'recalculates when the tax address is picked by id' do
                expect(cart).to receive(:recalculate_for_address_change!)

                result = described_class.call(cart: cart, params: { billing_address_id: other_bill.prefixed_id })

                expect(result).to be_success
                expect(cart.reload.bill_address_id).to eq(other_bill.id)
              end
            end

            context 'when tax is computed from the shipping address' do
              before { stub_store_preferences(store, tax_using_ship_address: true) }

              it 'does not rebuild delivery proposals' do
                cart.rebuild_fulfillments!
                fulfillment_ids = cart.fulfillments.pluck(:id)

                expect(cart).not_to receive(:recalculate_for_address_change!)

                result = described_class.call(cart: cart, params: { billing_address_id: other_bill.prefixed_id })

                expect(result).to be_success
                expect(cart.reload.fulfillments.pluck(:id)).to eq(fulfillment_ids)
              end
            end
          end
        end
      end

      describe 'default address filling on checkout entry' do
        let(:default_bill) { create_address(address1: '14 Lovely Street', owner: user) }
        let(:default_ship) { create_address(address1: '15 Lovely Street', owner: user) }

        before { user.update!(bill_address: default_bill, ship_address: default_ship) }

        it 'fills blank slots from the customer saved defaults once in checkout' do
          described_class.call(cart: cart, params: { email: 'buyer@example.com' })

          expect(cart.reload.bill_address_id).to eq(default_bill.id)
          expect(cart.ship_address_id).to eq(default_ship.id)
        end

        it 'never fills before checkout begins' do
          described_class.call(cart: cart, params: { customer_note: 'gift please' })

          expect(cart.reload.bill_address_id).to be_nil
          expect(cart.ship_address_id).to be_nil
        end

        it 'does not overwrite an explicitly provided address' do
          explicit = create_address(address1: '16 Lovely Street', owner: user)
          described_class.call(cart: cart, params: { email: 'buyer@example.com', shipping_address_id: explicit.prefixed_id })

          expect(cart.reload.ship_address_id).to eq(explicit.id)
          expect(cart.bill_address_id).to eq(default_bill.id)
        end

        it 'does nothing for guest carts' do
          guest_cart = create_cart(customer: nil)

          described_class.call(cart: guest_cart, params: { email: 'guest@example.com' })

          expect(guest_cart.reload.ship_address_id).to be_nil
        end
      end

      describe 'billing address does not reset checkout state' do
        let(:country) { Spree::Country.by_iso('US') }
        let!(:state) { Spree::State.resolve(country.iso, 'NY') }
        let(:cart) do
          create_cart(email: 'buyer@example.com', ship_address: create_address(
            address1: '17 Lovely Street',
            owner: user
          ))
        end

        let(:params) do
          {
            billing_address: {
              first_name: 'Jane',
              last_name: 'Doe',
              address1: '456 Oak Ave',
              city: 'New York',
              postal_code: '10002',
              country_code: 'US',
              state_abbr: 'NY',
              phone: '555-9999'
            }
          }
        end

        it 'preserves existing delivery proposals' do
          cart.rebuild_fulfillments!
          fulfillment_ids = cart.fulfillments.pluck(:id)
          expect(fulfillment_ids).not_to be_empty

          expect(subject).to be_success

          expect(cart.reload.fulfillments.pluck(:id)).to eq(fulfillment_ids)
        end
      end

      describe 'use_shipping (billing same as shipping)' do
        let(:country) { Spree::Country.by_iso('US') }
        let!(:state) { Spree::State.resolve(country.iso, 'NY') }

        let(:shipping_address) do
          {
            first_name: 'John',
            last_name: 'Doe',
            address1: '123 Main St',
            city: 'New York',
            postal_code: '10001',
            country_code: 'US',
            state_abbr: 'NY',
            phone: '555-1234'
          }
        end

        it 'copies shipping address to billing address' do
          # First set a shipping address
          result = described_class.call(cart: cart, params: { shipping_address: shipping_address })
          expect(result).to be_success

          # Then use_shipping to copy it to billing
          result = described_class.call(cart: cart, params: { use_shipping: true })
          expect(result).to be_success

          cart.reload
          expect(cart.bill_address).to be_present
          expect(cart.bill_address.first_name).to eq('John')
          expect(cart.bill_address.address1).to eq('123 Main St')
          expect(cart.bill_address.postal_code).to eq('10001')
        end

        it 'works when set alongside shipping address in the same request' do
          params = { shipping_address: shipping_address, use_shipping: true }
          result = described_class.call(cart: cart, params: params)
          expect(result).to be_success

          cart.reload
          expect(cart.ship_address.first_name).to eq('John')
          expect(cart.bill_address.first_name).to eq('John')
          expect(cart.bill_address.address1).to eq(cart.ship_address.address1)
        end

        it 'does not copy when use_shipping is false' do
          # Set shipping address first
          described_class.call(cart: cart, params: { shipping_address: shipping_address })
          original_bill_address_id = cart.reload.bill_address_id

          result = described_class.call(cart: cart, params: { use_shipping: false })
          expect(result).to be_success
          expect(cart.reload.bill_address_id).to eq(original_bill_address_id)
        end
      end

      describe 'address ownership' do
        let(:other_user) { spree_customers(:jane) }
        let(:other_users_address) { create_address(address1: '18 Lovely Street', owner: other_user) }

        shared_examples 'ignores other users address' do |address_type|
          context "when using another user's address for #{address_type}" do
            let(:params) { { address_type => { id: other_users_address.prefixed_id } } }

            it 'ignores the address and keeps original' do
              original_address_id = cart.public_send(:"#{address_type}_id")
              expect(subject).to be_success
              expect(cart.reload.public_send(:"#{address_type}_id")).to eq(original_address_id)
              expect(cart.public_send(:"#{address_type}_id")).not_to eq(other_users_address.id)
            end
          end

          context "when using another user's address via #{address_type}_id" do
            let(:params) { { :"#{address_type}_id" => other_users_address.prefixed_id } }

            it 'ignores the address and keeps original' do
              original_address_id = cart.public_send(:"#{address_type}_id")
              expect(subject).to be_success
              expect(cart.reload.public_send(:"#{address_type}_id")).to eq(original_address_id)
              expect(cart.public_send(:"#{address_type}_id")).not_to eq(other_users_address.id)
            end
          end
        end

        include_examples 'ignores other users address', :shipping_address
        include_examples 'ignores other users address', :billing_address

        context 'when the cart has no user (guest cart)' do
          let(:cart) { create_cart(customer: nil) }
          let(:params) { { shipping_address_id: other_users_address.prefixed_id } }

          it 'ignores address_id params and keeps existing address' do
            original_address_id = cart.ship_address_id
            expect(subject).to be_success
            expect(cart.reload.ship_address_id).to eq(original_address_id)
          end
        end
      end

      describe 'updating metadata' do
        let(:params) { { metadata: { 'erp_id' => '12345', 'source' => 'mobile' } } }

        it 'merges metadata into the cart' do
          expect(subject).to be_success
          expect(cart.reload.metadata).to include('erp_id' => '12345', 'source' => 'mobile')
        end

        context 'with existing metadata' do
          before { cart.update!(metadata: { 'existing_key' => 'existing_value' }) }

          let(:params) { { metadata: { 'new_key' => 'new_value' } } }

          it 'merges without removing existing keys' do
            expect(subject).to be_success
            expect(cart.reload.metadata).to include('existing_key' => 'existing_value', 'new_key' => 'new_value')
          end
        end
      end

      describe 'updating multiple fields' do
        let(:country) { Spree::Country.by_iso('US') }
        let!(:state) { Spree::State.resolve(country.iso, 'NY') }

        let(:params) do
          {
            email: 'customer@example.com',
            customer_note: 'Handle with care',
            shipping_address: {
              first_name: 'John',
              last_name: 'Doe',
              address1: '123 Main St',
              city: 'New York',
              postal_code: '10001',
              country_code: 'US',
              state_abbr: 'NY'
            }
          }
        end

        it 'updates all fields in a single transaction' do
          expect(subject).to be_success
          cart.reload
          expect(cart.email).to eq('customer@example.com')
          expect(cart.customer_note).to eq('Handle with care')
          expect(cart.shipping_address.first_name).to eq('John')
        end
      end

      describe 'setting line items' do
        let(:variant) { spree_variants(:other_elsewhere) }

        before do
          variant.stock_levels.first.update!(count_on_hand: 10)
        end

        context 'with new line_items' do
          let(:params) do
            {
              items: [
                { variant_id: variant.prefixed_id, quantity: 2 }
              ]
            }
          end

          it 'adds line items to the cart' do
            expect(subject).to be_success
            cart.reload
            line_item = cart.line_items.find_by(variant: variant)
            expect(line_item).to be_present
            expect(line_item.quantity).to eq(2)
          end
        end

        context 'with existing line item (upsert)' do
          let!(:existing_line_item) { cart.line_items.first }
          let(:existing_variant) { existing_line_item.variant }

          before do
            store.products << existing_variant.product unless store.products.include?(existing_variant.product)
          end

          let(:params) do
            {
              items: [
                { variant_id: existing_variant.prefixed_id, quantity: 7 }
              ]
            }
          end

          it 'sets quantity instead of incrementing' do
            expect(subject).to be_success
            expect(existing_line_item.reload.quantity).to eq(7)
          end
        end

        context 'with invalid variant_id' do
          let(:params) do
            {
              items: [
                { variant_id: 'variant_invalid999', quantity: 1 }
              ]
            }
          end

          it 'raises RecordNotFound with variant details' do
            expect { subject }.to raise_error(ActiveRecord::RecordNotFound) do |error|
              expect(error.model).to eq('Spree::Variant')
              expect(error.message).to include('variant_invalid999')
            end
          end
        end

        context "with a variant outside the buyer's catalogs" do
          let(:hidden) { spree_variants(:other_elsewhere) }
          let(:company) { Spree::Company.create!(name: 'Acme Corp 4', store: store) }
          let(:open_company) { Spree::Company.create!(name: 'Acme Corp 5', store: store) }
          let(:params) { { items: [{ variant_id: hidden.prefixed_id, quantity: 1 }] } }

          before do
            hidden.stock_levels.first.update!(count_on_hand: 10)
            catalog = Spree::Catalog.create!(name: 'Wholesale Catalog 1', active: true, store: store)
            Spree::CatalogProduct.create!(
              catalog: catalog,
              product: create_product(name: 'Product 3', sku: 'PRODUCT-3', store: store)
            )
            Spree::CatalogAssignment.create!(catalog: catalog, assignable: company)
            Spree::CompanyMembership.create!(company: company, customer: user)
          end

          it 'refuses the item and leaves the cart as it was' do
            expect { subject }.to raise_error(ActiveRecord::RecordNotFound)
            expect(cart.reload.line_items.map(&:variant)).not_to include(hidden)
          end

          it 'checks the items against a company named in the same request' do
            Spree::CompanyMembership.create!(company: open_company, customer: user)
            cart.update!(company: open_company)

            expect {
              described_class.call(cart: cart, params: params.merge(company_id: company.prefixed_id))
            }.to raise_error(ActiveRecord::RecordNotFound)
          end

          # A claimed guest cart can already hold the line; resending the cart
          # must not fail every other change in the request. Checkout judges it.
          it 'still applies a quantity edit to a line already in the cart' do
            line_item = Spree::LineItem.create!(quantity: 1, price: 10, cart: cart, order: nil, variant: hidden)

            result = described_class.call(cart: cart, params: params.merge(email: 'buyer@example.com', items: [{ variant_id: hidden.prefixed_id, quantity: 3 }]))

            expect(result).to be_success
            expect(line_item.reload.quantity).to eq(3)
            expect(cart.reload.email).to eq('buyer@example.com')
          end
        end
      end

      describe 'error handling' do
        context 'with invalid address prefix_id' do
          let(:params) { { shipping_address_id: 'addr_invalid123' } }

          it 'succeeds but does not change the address' do
            original_address_id = cart.ship_address_id
            expect(subject).to be_success
            expect(cart.reload.ship_address_id).to eq(original_address_id)
          end
        end

        context 'when the cart save fails' do
          let(:params) { { email: 'new@example.com' } }

          before do
            allow(cart).to receive(:save!).and_raise(ActiveRecord::RecordInvalid.new(cart))
          end

          it 'returns failure with error message' do
            expect(subject).to be_failure
          end
        end
      end

      describe 'parameter normalization' do
        let(:params) { { 'email' => 'string_key@example.com' } }

        it 'handles string keys' do
          expect(subject).to be_success
          expect(cart.reload.email).to eq('string_key@example.com')
        end
      end

      describe 'stock reservations' do
        subject { described_class.call(cart: cart, params: params) }

        let(:cart) { create_cart(customer: nil) }
        let(:country) { Spree::Country.by_iso('US') }
        let!(:us_state) { Spree::State.resolve(country.iso, 'NY') }
        let!(:zone) { Spree::Zone.create!(name: 'Zone 1') }
        let!(:shipping_method) { create_delivery_method(name: 'UPS Ground 4') }
        let(:address_params) do
          {
            first_name: 'Buyer', last_name: 'McGee',
            address1: '1 Test St', city: 'New York',
            postal_code: '10001', country_code: 'US', state_abbr: 'NY',
            phone: '555-0100'
          }
        end

        before do
          cart.line_items.first.variant.stock_levels.first.update!(backorderable: false)
          cart.line_items.first.variant.stock_levels.first.set_count_on_hand(20)
        end

        context 'cart → checkout transition' do
          let(:params) { { email: 'buyer@example.com', shipping_address: address_params } }

          it 'creates reservations when entering checkout' do
            expect { subject }.to change { Spree::StockReservation.where(cart_id: cart.id).count }.by_at_least(1)
            expect(cart.reload.in_checkout?).to be(true)
          end
        end

        context 'in-checkout mutation' do
          before do
            described_class.call(cart: cart, params: { email: 'buyer@example.com', shipping_address: address_params })
          end

          let(:params) { { customer_note: 'please ring bell' } }

          it 'extends existing reservations' do
            original_expiry = Spree::StockReservation.where(cart_id: cart.id).maximum(:expires_at)

            travel_to(2.minutes.from_now) do
              described_class.call(cart: cart, params: params)
            end

            expect(Spree::StockReservation.where(cart_id: cart.id).maximum(:expires_at)).to be > original_expiry
          end

          it 'reserves again when the destination changes, since the units may ship from elsewhere' do
            cart.line_items.first.variant.stock_levels.first.update!(backorderable: true)

            described_class.call(cart: cart, params: { shipping_address: address_params.merge(city: 'Brooklyn', postal_code: '11201') })

            expect(Spree::StockReservation.where(cart_id: cart.id)).to be_empty
          end
        end

        context 'when another checkout holds every unit at one location' do
          let(:params) { { email: 'buyer@example.com', shipping_address: address_params } }
          let(:variant) { cart.line_items.first.variant }
          let(:held_level) { variant.stock_levels.first }
          let(:free_level) { create_stock_location(name: 'Location 5', store: store).stock_level_or_create(variant) }

          before do
            variant.stock_levels.where.not(id: held_level.id).update_all(backorderable: false, count_on_hand: 0)
            cart.line_items.first.update_column(:quantity, 1)
            held_level.set_count_on_hand(5)
            free_level.update!(backorderable: false)
            free_level.set_count_on_hand(3)
            other_cart = Spree::Cart.create!(currency: 'USD', store: store)
            other_line = Spree::LineItem.create!(price: 10, cart: other_cart, order: nil, variant: variant, quantity: 5)
            Spree::StockReservation.create!(
              cart: other_cart,
              line_item: other_line,
              stock_level: held_level,
              quantity: 5,
              expires_at: 10.minutes.from_now
            )
          end

          it 'saves the address and holds the unit where it is still free' do
            expect(subject).to be_success
            expect(cart.reload.ship_address).to be_present
            expect(Spree::StockReservation.where(cart_id: cart.id).pluck(:stock_level_id, :quantity)).to eq([[free_level.id, 1]])
          end

          it 'refuses the address when no location has a unit left free' do
            free_level.set_count_on_hand(0)

            expect(subject).to be_failure
            expect(subject.error.to_s).to include('has only 0 available')
            expect(cart.reload.ship_address).to be_nil
            expect(Spree::StockReservation.where(cart_id: cart.id)).to be_empty
          end
        end

        # Reverting to the `cart` state from inside Update isn't reachable via
        # the public params shape — `revert_to_address_state` only goes back to
        # `address`, never all the way to `cart`. The `cart?` branch of
        # sync_stock_reservations (Release) is exercised by Cart::Empty and
        # Cart::Destroy specs.

        context 'when Reserve fails with insufficient stock' do
          let(:params) { { email: 'changed@example.com', shipping_address: address_params } }

          before do
            # Bump line_item quantity above what stock_level can satisfy so that
            # select_stock_level still picks the item (count_on_hand > 0) but
            # the availability check fails.
            cart.line_items.first.update_column(:quantity, 5)
            cart.line_items.first.variant.stock_levels.first.set_count_on_hand(2)
          end

          it 'returns failure and rolls back the cart update' do
            previous_email = cart.email
            result = subject

            expect(result).to be_failure
            expect(result.error.to_s).to include('available')
            expect(cart.reload.email).to eq(previous_email)
            expect(Spree::StockReservation.where(cart_id: cart.id)).to be_empty
          end
        end
      end

      describe 'when the cart cannot be delivered' do
        subject { described_class.call(cart: cart, params: params) }

        let!(:cart) { create_cart(customer: nil) }
        let!(:shipping_method) { create_delivery_method(name: 'UPS Ground 5') }
        let(:country) { Spree::Country.by_iso('US') }
        let!(:us_state) { Spree::State.resolve(country.iso, 'NY') }
        let(:params) do
          { email: 'buyer@example.com',
            shipping_address: {
              first_name: 'Buyer', last_name: 'McGee',
              address1: '1 Test St', city: 'New York',
              postal_code: '10001', country_code: 'US', state_abbr: 'NY',
              phone: '555-0100'
            } }
        end
        # a profile with no delivery methods cannot fulfill anything
        let(:empty_profile) { Spree::DeliveryProfiles::Shipping.create!(store: store, name: "Empty #{SecureRandom.hex(4)}") }

        before do
          cart.line_items.each { |line_item| line_item.variant.product.update!(delivery_profile: empty_profile) }
          cart.reload
        end

        it 'leaves the cart with no fulfillments and the delivery requirement unmet', :aggregate_failures do
          expect(subject).to be_success
          expect(cart.reload.fulfillments).to be_empty

          requirements = Spree::Checkout::Requirements.new(cart.reload).call
          expect(requirements.map { |requirement| requirement[:step] }).to include('delivery')
        end
      end
    end

    describe 'when a strict store cannot confirm prices' do
      let(:store) { @default_store }
      let(:cart) { Spree::Cart.create!(currency: 'USD', store: store) }
      let(:variant) { spree_variants(:large_mug).tap { |variant| variant.update!(prices: [{ currency: 'USD', amount: 20 }]) } }

      let(:failing_provider) do
        Class.new(Spree::PricingProvider::Base) do
          def self.key = 'contract'
          def price_for(_context) = raise(Timeout::Error)
        end
      end

      before do
        Spree::LineItem.create!(price: 10, order: cart, variant: variant, quantity: 1)
        Spree.pricing_providers << failing_provider
        stub_store_preferences(store, pricing_provider: 'contract')
      end

      after { Spree.pricing_providers.delete(failing_provider) }

      # The address change and the prices are one decision: committing a new
      # destination while refusing to price for it would leave the cart showing
      # figures nobody stood behind.
      it 'rolls the address change back rather than committing it unpriced' do
        result = described_class.call(
          cart: cart,
          params: { shipping_address: { firstname: 'Ada', lastname: 'Lovelace', address1: '1 Main St',
                                        city: 'New York', zipcode: '10001', phone: '555-0100',
                                        country_code: 'US', state_code: 'NY' } }
        )

        expect(result).to be_failure
        # The object handed back must not still carry the rolled-back address:
        # a caller that renders it would show an address the database refused.
        expect(cart.ship_address_id).to be_nil
        expect(cart.reload.shipping_address).to be_nil
      end
    end

    # An abandoned presigned upload leaves the blob row behind without its bytes,
    # and the buyer's client may still send back the signed id it was handed.
    describe 'a purchase order document whose upload never completed' do
      let(:orphan_blob) do
        ActiveStorage::Blob.create_before_direct_upload!(
          filename: 'po.pdf', byte_size: 12, checksum: 'x' * 22,
          content_type: 'application/pdf', service_name: Spree.private_storage_service_name
        )
      end

      it 'reports a readable message instead of an exception class name' do
        result = described_class.call(cart: cart, params: { po_document_signed_id: orphan_blob.signed_id })

        expect(result).to be_failure
        expect(result.error.to_s).to include(I18n.t('spree.po_document_upload_incomplete'))
        expect(result.error.to_s).not_to include('ActiveStorage')
      end
    end
  end
end
