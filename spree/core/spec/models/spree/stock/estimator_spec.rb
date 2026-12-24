require 'spec_helper'

module Spree
  module Stock
    describe Estimator, type: :model do
      use_record_fixtures

      subject { Estimator.new(order) }

      let!(:shipping_method) do
        Spree::DeliveryMethod.create!(
          name: 'UPS Ground 1',
          calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)
        )
      end
      let(:package)          { Package.new(spree_stock_locations(:warehouse)) }
      let(:ship_address)     { spree_addresses(:home) }
      let(:order)            { Spree::Order.new(currency: 'USD', ship_address: ship_address) }

      # On a marketplace, which methods quote a package is decided here and
      # nowhere else (docs/plans/6.0-multi-vendor-marketplace.md, Decision 13).
      describe 'seller-owned methods' do
        let(:seller) { spree_sellers(:newcomer) }
        let(:other_seller) { spree_sellers(:other_newcomer) }
        let(:sellers_warehouse) do
          Spree::StockLocation.create!(
            name: 'Location 1',
            country_code: 'US',
            state_code: 'NY',
            active: true,
            backorderable_default: true,
            propagate_all_variants: false,
            store: @default_store,
            seller: seller
          )
        end
        let(:package) { Package.new(sellers_warehouse) }

        let!(:own_method) do
          Spree::DeliveryMethod.create!(
            name: 'UPS Ground 2',
            calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
            store: @default_store,
            seller: seller
          )
        end
        let!(:shared_method) do
          Spree::DeliveryMethod.create!(
            name: 'UPS Ground 3',
            calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
            store: @default_store,
            available_to_sellers: true
          )
        end
        let!(:unshared_method) do
          Spree::DeliveryMethod.create!(
            name: 'UPS Ground 4',
            calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
            store: @default_store
          )
        end
        let!(:rivals_method) do
          Spree::DeliveryMethod.create!(
            name: 'UPS Ground 5',
            calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
            store: @default_store,
            seller: other_seller
          )
        end

        before do
          allow(package).to receive_messages(
            eligible_delivery_methods: [own_method, shared_method, unshared_method, rivals_method]
          )
        end

        it "quotes a seller's package with their own methods and the shared ones" do
          quoted = subject.delivery_rates(package).map(&:delivery_method)

          expect(quoted).to contain_exactly(own_method, shared_method)
        end

        context 'when the package comes out of the marketplace’s own warehouse' do
          let(:sellers_warehouse) do
            Spree::StockLocation.create!(
              name: 'Location 2',
              country_code: 'US',
              state_code: 'NY',
              active: true,
              backorderable_default: true,
              propagate_all_variants: false,
              store: @default_store
            )
          end

          it 'quotes the marketplace methods only' do
            quoted = subject.delivery_rates(package).map(&:delivery_method)

            expect(quoted).to contain_exactly(shared_method, unshared_method)
          end
        end
      end

      # A free pickup option must not silently become every order's delivery
      # method — "delivery" means shipping unless the buyer says otherwise.
      describe 'default rate selection' do
        # Pickup only quotes from a counter customers may collect at, and the
        # package's location must be the persisted one the method serves.
        let(:counter) do
          Spree::StockLocation.create!(
            name: 'Location 3',
            country_code: 'US',
            state_code: 'NY',
            active: true,
            backorderable_default: true,
            propagate_all_variants: false,
            pickup_enabled: true
          )
        end
        let(:package) { Package.new(counter) }
        let(:pickup) do
          Spree::DeliveryMethod.create!(
            fulfillment_provider: 'Spree::FulfillmentProvider::Pickup',
            calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 0),
            name: 'Store Pickup'
          )
        end

        before do
          pickup.calculator.update!(preferences: { amount: 0, currency: 'USD' })
          shipping_method.calculator.update!(preferences: { amount: 5, currency: 'USD' })
        end

        it 'selects the cheapest rate that ships, not a cheaper pickup rate' do
          allow(package).to receive_messages(eligible_delivery_methods: [pickup, shipping_method])

          rates = subject.delivery_rates(package)

          # Pickup is free and therefore sorts first, but shipping is default.
          expect(rates.first.delivery_method).to eq(pickup)
          expect(rates.detect(&:selected).delivery_method).to eq(shipping_method)
        end

        it 'falls back to the cheapest rate when nothing ships' do
          allow(package).to receive_messages(eligible_delivery_methods: [pickup])

          rates = subject.delivery_rates(package)

          expect(rates.detect(&:selected).delivery_method).to eq(pickup)
        end
      end

      context '#shipping rates' do
        before do
          allow_any_instance_of(DeliveryMethod).to receive_message_chain(:calculator, :available?).and_return(true)
          allow_any_instance_of(DeliveryMethod).to receive_message_chain(:calculator, :compute).and_return(4.00)
          allow_any_instance_of(DeliveryMethod).to receive_message_chain(:calculator, :preferences).and_return(currency: currency)
          allow_any_instance_of(DeliveryMethod).to receive_message_chain(:calculator, :supports_currency?) { |quoted| currency.blank? || quoted == currency }
          allow_any_instance_of(DeliveryMethod).to receive_message_chain(:calculator, :marked_for_destruction?)

          allow(package).to receive_messages(eligible_delivery_methods: [shipping_method])
        end

        let(:currency) { 'USD' }

        shared_examples_for 'shipping rate matches' do
          it 'returns shipping rates' do
            delivery_rates = subject.delivery_rates(package)
            expect(delivery_rates.first.cost).to eq 4.00
          end
        end

        shared_examples_for "shipping rate doesn't match" do
          it 'does not return shipping rates' do
            delivery_rates = subject.delivery_rates(package)
            expect(delivery_rates).to eq([])
          end
        end

        context "when the order's ship address is in the same zone" do
          it_behaves_like 'shipping rate matches'
        end

        context "when the order's ship address is in a different zone" do
          before do
            # Any real country the order doesn't ship to — the order's address
            # is in the US, and invented codes don't resolve any more.
            zone = Spree::DeliveryZone.create!(name: 'Delivery Zone 1')
            zone.members.create!(member_type: 'country', country_code: 'JP')
            shipping_method.update!(delivery_zone: zone)
          end

          it_behaves_like "shipping rate doesn't match"
        end

        context 'pickup methods are gated on the package source location' do
          let(:shipping_method) do
            Spree::DeliveryMethod.create!(
              name: 'Store pickup 2',
              fulfillment_provider: 'Spree::FulfillmentProvider::Pickup',
              calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 0)
            )
          end

          context 'when the package is sourced from a plain warehouse' do
            it_behaves_like "shipping rate doesn't match"
          end

          context 'when the package is sourced from a pickup-enabled location' do
            let(:package) do
              Package.new(Spree::StockLocation.create!(
                            name: 'Location 4',
                            country_code: 'US',
                            state_code: 'NY',
                            active: true,
                            backorderable_default: true,
                            propagate_all_variants: false,
                            pickup_enabled: true
                          ))
            end

            it_behaves_like 'shipping rate matches'
          end

          context 'when a ship-to-store counter accepts remote stock' do
            let!(:any_policy_counter) do
              Spree::StockLocation.create!(
                name: 'Location 5',
                country_code: 'US',
                state_code: 'NY',
                active: true,
                backorderable_default: true,
                propagate_all_variants: false,
                pickup_enabled: true,
                pickup_stock_policy: 'any'
              )
            end

            it_behaves_like 'shipping rate matches'
          end
        end

        context 'when the calculator is not available for that order' do
          before { allow_any_instance_of(DeliveryMethod).to receive_message_chain(:calculator, :available?).and_return(false) }

          it_behaves_like "shipping rate doesn't match"
        end

        context 'when the currency is nil' do
          let(:currency) { nil }

          it_behaves_like 'shipping rate matches'
        end

        context 'when the currency is an empty string' do
          let(:currency) { '' }

          it_behaves_like 'shipping rate matches'
        end

        context "if the currency is different than the order's currency" do
          let(:currency) { 'GBP' }

          it_behaves_like "shipping rate doesn't match"
        end

        it 'sorts shipping rates by cost' do
          shipping_methods = Array.new(3) do
            Spree::DeliveryMethod.create!(
              name: "UPS Ground #{SecureRandom.hex(3)}",
              calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)
            )
          end
          allow(shipping_methods[0]).to receive_message_chain(:calculator, :compute).and_return(5.00)
          allow(shipping_methods[1]).to receive_message_chain(:calculator, :compute).and_return(3.00)
          allow(shipping_methods[2]).to receive_message_chain(:calculator, :compute).and_return(4.00)

          allow(subject).to receive(:delivery_methods).and_return(shipping_methods)

          expect(subject.delivery_rates(package).map(&:cost)).to eq [3.00, 4.00, 5.00]
        end

        context 'general shipping methods' do
          let(:shipping_methods) do
            Array.new(2) do
              Spree::DeliveryMethod.create!(
                name: "UPS Ground #{SecureRandom.hex(3)}",
                calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)
              )
            end
          end

          it 'selects the most affordable shipping rate' do
            allow(shipping_methods[0]).to receive_message_chain(:calculator, :compute).and_return(5.00)
            allow(shipping_methods[1]).to receive_message_chain(:calculator, :compute).and_return(3.00)

            allow(subject).to receive(:delivery_methods).and_return(shipping_methods)

            expect(subject.delivery_rates(package).sort_by(&:cost).map(&:selected)).to eq [true, false]
          end

          it "selects the most affordable shipping rate and doesn't raise exception over nil cost" do
            allow(shipping_methods[0]).to receive_message_chain(:calculator, :compute).and_return(1.00)
            allow(shipping_methods[1]).to receive_message_chain(:calculator, :compute).and_return(nil)

            allow(subject).to receive(:delivery_methods).and_return(shipping_methods)

            expect(subject.delivery_rates(package).map { |rate| [rate.cost, rate.selected] }).to eq [[1.00, true]]
          end
        end

        context 'involves backend only shipping methods' do
          let(:backend_method) do
            Spree::DeliveryMethod.create!(
              name: 'UPS Ground 8',
              calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
              storefront_visible: false
            )
          end
          let(:generic_method) do
            Spree::DeliveryMethod.create!(
              name: 'UPS Ground 9',
              calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)
            )
          end

          before do
            allow(backend_method).to receive_message_chain(:calculator, :compute).and_return(0.00)
            allow(generic_method).to receive_message_chain(:calculator, :compute).and_return(5.00)
            allow(package).to receive(:eligible_delivery_methods).and_return([backend_method, generic_method])
          end

          it 'does not return backend rates at all' do
            expect(subject.delivery_rates(package).map(&:shipping_method_id)).to eq([generic_method.id])
          end

          # regression for #3287
          it "doesn't select backend rates even if they're more affordable" do
            expect(subject.delivery_rates(package).map(&:selected)).to eq [true]
          end
        end

        context 'includes tax adjustments if applicable' do
          let!(:tax_rate) do
            Spree::TaxRate.create!(
              tax_category: Spree::TaxCategory.create!(name: 'Tax Category 1'),
              name: 'Tax Rate 1',
              amount: 0.1,
              country_code: order.tax_address.country&.iso
            )
          end

          before do
            Spree::DeliveryMethod.all.each do |sm|
              sm.tax_category_id = tax_rate.tax_category_id
              sm.save
            end
            package.eligible_delivery_methods.map(&:reload)
          end

          it 'links the shipping rate and the tax rate' do
            delivery_rates = subject.delivery_rates(package)
            expect(delivery_rates.first.tax_rate).to eq(tax_rate)
          end
        end

        # The cost is charged as quoted wherever the parcel goes; whether its
        # tax sits inside it is the market's choice (DeliveryRate#tax_amount).
        context 'when the order ships to another country that charges VAT' do
          let(:tax_category) { Spree::TaxCategory.create!(name: 'Tax Category 2') }
          let!(:shipping_method) do
            Spree::DeliveryMethod.create!(
              name: 'UPS Ground 10',
              calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
              tax_category: tax_category
            )
          end
          let(:other_country) { Spree::Country.by_iso('FR') }
          let!(:other_vat) do
            Spree::TaxRate.create!(
              name: 'Tax Rate 2',
              country_code: other_country&.iso,
              amount: 0.3,
              tax_category: shipping_method.tax_category
            )
          end

          before do
            allow(order).to receive(:tax_address).
              and_return(Spree::Address.create!(
                           first_name: 'John',
                           last_name: 'Doe',
                           address1: '1 Lovely Street',
                           city: 'New York',
                           company: 'Company',
                           phone: '555-555-0199',
                           country_code: other_country.iso,
                           state_code: nil,
                           state_name: 'Paris',
                           zipcode: '75001'
                         ))
          end

          it_behaves_like 'shipping rate matches'
        end
      end

      # Per-channel rates: one profile, one warehouse, different prices for
      # different buyers (docs/plans/6.0-channel-delivery.md).
      describe 'channel-restricted methods' do
        it 'quotes a channel-restricted method only to that channel' do
          wholesale = Spree::Channel.create!(code: 'channel-1', store: @default_store, name: "Wholesale #{SecureRandom.hex(3)}")
          retail = Spree::Channel.create!(code: 'channel-2', store: @default_store, name: "Retail #{SecureRandom.hex(3)}")

          wholesale_rate = Spree::DeliveryMethod.create!(
            calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
            store: @default_store,
            name: 'Wholesale Rate'
          )
          wholesale_rate.rules = [{ type: 'channel_rule', preferences: { channel_ids: [wholesale.prefixed_id] } }]
          wholesale_rate.save!

          wholesale_order = spree_orders(:draft).tap { |order| order.update!(channel: wholesale) }
          retail_order = spree_orders(:other_draft).tap { |order| order.update!(channel: retail) }

          wholesale_names = Spree::Stock::Coordinator.new(wholesale_order).packages.
            flat_map { |package| package.delivery_rates.map(&:name) }
          retail_names = Spree::Stock::Coordinator.new(retail_order).packages.
            flat_map { |package| package.delivery_rates.map(&:name) }

          expect(wholesale_names).to include('Wholesale Rate')
          expect(retail_names).not_to include('Wholesale Rate')
        end
      end

      # Host apps override the eligibility seam to add their own rules. The
      # 6.0 rename must not silently skip overrides written against the old
      # name — that would quote rates the host meant to filter out.
      describe 'eligibility seam overrides' do
        let(:package) { Package.new(spree_stock_locations(:warehouse)) }

        it 'still invokes a legacy #shipping_methods override' do
          called = false
          estimator = Class.new(Estimator) do
            define_method(:shipping_methods) { |_pkg, _audience| called = true; [] }
          end.new(order)

          estimator.delivery_rates(package)
          expect(called).to be true
        end

        it 'invokes a modern #delivery_methods override' do
          called = false
          estimator = Class.new(Estimator) do
            define_method(:delivery_methods) { |_pkg, _audience| called = true; [] }
          end.new(order)

          estimator.delivery_rates(package)
          expect(called).to be true
        end
      end

      # Quoting dispatches through the method's rate provider, so a carrier
      # provider replaces calculator pricing while the surrounding filtering,
      # tax and sorting behavior stays identical.
      describe 'rate provider dispatch' do
        let(:delivery_method) do
          Spree::DeliveryMethod.create!(
            name: 'UPS Ground 12',
            calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)
          )
        end
        let(:package) { Package.new(spree_stock_locations(:warehouse)) }

        before do
          allow(package).to receive_messages(eligible_delivery_methods: [delivery_method])
        end

        it 'defaults to the Internal provider, pricing through the calculator' do
          expect(delivery_method.rate_provider_instance).to be_a(Spree::DeliveryRateProvider::Internal)

          allow(delivery_method.calculator).to receive(:compute).and_return(7.00)

          expect(subject.delivery_rates(package).first.cost).to eq(7.00)
        end

        it 'prices through a configured external provider instead of the calculator' do
          provider_class = Class.new(Spree::DeliveryRateProvider::Base) do
            def estimate(_package)
              Spree::DeliveryRateProvider::Estimate.new(cost: BigDecimal('9.99'), carrier: 'UPS')
            end
          end
          stub_const('CarrierRateProvider', provider_class)

          allow(delivery_method).to receive(:rate_provider_instance).and_return(provider_class.new(delivery_method))
          expect(delivery_method.calculator).not_to receive(:compute)

          expect(subject.delivery_rates(package).first.cost).to eq(BigDecimal('9.99'))
        end

        it 'carries the carrier metadata from the estimate onto the rate' do
          provider_class = Class.new(Spree::DeliveryRateProvider::Base) do
            def estimate(_package)
              Spree::DeliveryRateProvider::Estimate.new(
                cost: BigDecimal('9.99'),
                carrier: 'UPS',
                service_level: 'Ground',
                estimated_delivery_date: Date.new(2026, 8, 20),
                metadata: { 'quote_id' => 'rate_123' }
              )
            end
          end
          stub_const('EnrichedRateProvider', provider_class)

          allow(delivery_method).to receive(:rate_provider_instance).and_return(provider_class.new(delivery_method))

          rate = subject.delivery_rates(package).first
          expect(rate.carrier).to eq('UPS')
          expect(rate.service_level).to eq('Ground')
          expect(rate.estimated_delivery_date).to eq(Date.new(2026, 8, 20))
          expect(rate.metadata['quote_id']).to eq('rate_123')
        end

        let(:unpriced_provider_class) do
          Class.new(Spree::DeliveryRateProvider::Base) do
            def estimate(_package)
              Spree::DeliveryRateProvider::Estimate.new(cost: 0, unpriced: true, name: 'Freight')
            end
          end
        end

        # A provider-priced method carries a calculator nobody reads; its
        # leftover currency must not hide the method from foreign carts —
        # freight exists for exactly those.
        describe 'a freight method on a foreign-currency cart' do
          let(:eur_order) { spree_orders(:draft).tap { |order| order.update!(currency: 'EUR') } }

          before do
            # A relation, not the outer describe's array: an order with a
            # store reaches the store-methods merge, which arrays cannot.
            allow(package).to receive_messages(
              eligible_delivery_methods: Spree::DeliveryMethod.where(id: delivery_method.id)
            )
          end

          it 'is offered although its unused calculator only speaks the store currency' do
            delivery_method.update!(rate_provider: 'Spree::DeliveryRateProvider::Freight')
            expect(delivery_method.calculator.supports_currency?('EUR')).to be(false)

            rates = Spree::Stock::Estimator.new(eur_order).delivery_rates(package)

            expect(rates.map(&:delivery_method)).to include(delivery_method)
            expect(rates.detect { |rate| rate.delivery_method == delivery_method }.unpriced).to be(true)
          end

          it 'still hides a calculator-priced method that cannot price the currency' do
            expect(delivery_method.calculator.supports_currency?('EUR')).to be(false)

            rates = Spree::Stock::Estimator.new(eur_order).delivery_rates(package)

            expect(rates.map(&:delivery_method)).not_to include(delivery_method)
          end
        end

        describe 'unpriced rates' do
          before do
            stub_const('UnpricedRateProvider', unpriced_provider_class)
            allow(delivery_method).to receive(:rate_provider_instance).
              and_return(unpriced_provider_class.new(delivery_method))
          end

          it 'marks the rate unpriced rather than pricing it at nothing' do
            rate = subject.delivery_rates(package).first

            expect(rate.unpriced).to be(true)
            expect(rate).not_to be_free
          end

          # A percentage of an unknown price is still unknown, so the handling
          # markup a merchant set for real carrier quotes must not apply.
          it 'skips the method markup' do
            delivery_method.update!(markup_percent: 50, markup_flat: 10)

            expect(subject.delivery_rates(package).first.cost).to be_zero
          end

          it 'resolves no tax rate against an amount nobody has quoted' do
            expect(subject.delivery_rates(package).first.tax_rate).to be_nil
          end

          it 'says the price is coming rather than showing an amount' do
            expect(subject.delivery_rates(package).first.display_price).
              to eq(I18n.t('spree.delivery_rates.quoted_after_review'))
          end
        end

        # A zero cost would otherwise sort first and be preselected, handing
        # every mixed offering to freight.
        describe 'unpriced rates beside priced ones' do
          let(:priced_method) do
            Spree::DeliveryMethod.create!(
              name: 'UPS Ground 13',
              calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)
            )
          end

          before do
            allow(priced_method.calculator).to receive(:compute).and_return(BigDecimal('25'))

            stub_const('MixedFreightProvider', unpriced_provider_class)
            allow(delivery_method).to receive(:rate_provider_instance).
              and_return(unpriced_provider_class.new(delivery_method))
            allow(package).to receive_messages(eligible_delivery_methods: [delivery_method, priced_method])
          end

          it 'preselects the priced rate' do
            selected = subject.delivery_rates(package).detect(&:selected)

            expect(selected.delivery_method).to eq(priced_method)
          end

          it 'sorts the unpriced rate last' do
            expect(subject.delivery_rates(package).last.unpriced).to be(true)
          end

          # The Estimator's in-memory order is thrown away the moment the
          # rates are persisted and read back through the association, which
          # is what the storefront actually receives.
          it 'keeps the unpriced rate last when the rates are read back' do
            fulfillment = spree_fulfillments(:empty_parcel)
            subject.delivery_rates(package).each do |rate|
              rate.update!(fulfillment: fulfillment)
            end

            expect(fulfillment.reload.delivery_rates.last.unpriced).to be(true)
          end
        end

        # One carrier method now yields one rate per service (decisions.md
        # 2026-08-09) — the provider returns several estimates and the
        # estimator fans them out, names them, and applies merchant controls.
        describe 'multi-rate providers' do
          let(:multi_rate_provider_class) do
            Class.new(Spree::DeliveryRateProvider::Base) do
              def estimates(_package)
                [
                  Spree::DeliveryRateProvider::Estimate.new(
                    cost: BigDecimal('9.40'), carrier: 'UPS', service_level: 'Ground'
                  ),
                  Spree::DeliveryRateProvider::Estimate.new(
                    cost: BigDecimal('28.10'), carrier: 'UPS', service_level: 'NextDayAir'
                  )
                ]
              end
            end
          end

          before do
            stub_const('MultiRateProvider', multi_rate_provider_class)
            allow(delivery_method).to receive(:rate_provider_instance).and_return(MultiRateProvider.new(delivery_method))
          end

          it 'builds one named rate per estimate from a single method' do
            rates = subject.delivery_rates(package)

            expect(rates.map(&:name)).to contain_exactly('UPS Ground', 'UPS NextDayAir')
            expect(rates.map(&:delivery_method_id).uniq).to eq([delivery_method.id])
            expect(rates.map(&:cost)).to contain_exactly(BigDecimal('9.40'), BigDecimal('28.10'))
          end

          it 'offers only the services with rows when the method narrows them' do
            delivery_method.services.create!(carrier: 'UPS', service: 'Ground')

            rates = subject.delivery_rates(package)

            expect(rates.map(&:name)).to eq(['UPS Ground'])
          end

          it 'renames a service through its row label' do
            delivery_method.services.create!(carrier: 'UPS', service: 'NextDayAir', label: 'UPS 1 day')

            rates = subject.delivery_rates(package)

            expect(rates.map(&:name)).to eq(['UPS 1 day'])
          end

          it 'applies the method-level markup to every service' do
            delivery_method.update!(markup_percent: 10, markup_flat: 1)

            rates = subject.delivery_rates(package)

            expect(rates.map(&:cost)).to contain_exactly(BigDecimal('11.34'), BigDecimal('31.91'))
          end

          it 'lets a service row override the method markup' do
            delivery_method.update!(markup_percent: 10)
            delivery_method.services.create!(carrier: 'UPS', service: 'Ground', markup_percent: 0, markup_flat: 2)
            delivery_method.services.create!(carrier: 'UPS', service: 'NextDayAir')

            rates = subject.delivery_rates(package)

            ground = rates.detect { |rate| rate.service_level == 'Ground' }
            express = rates.detect { |rate| rate.service_level == 'NextDayAir' }
            expect(ground.cost).to eq(BigDecimal('11.40'))
            expect(express.cost).to eq(BigDecimal('30.91'))
          end
        end

        it 'never applies markup to calculator-priced methods' do
          delivery_method.update!(markup_percent: 50, markup_flat: 10)
          allow(delivery_method.calculator).to receive(:compute).and_return(7.00)

          rate = subject.delivery_rates(package).first

          expect(rate.cost).to eq(7.00)
          expect(rate[:name]).to be_nil
          expect(rate.name).to eq(delivery_method.name)
        end

        it 'suppresses the method when the provider returns no estimate' do
          provider_class = Class.new(Spree::DeliveryRateProvider::Base) do
            def estimate(_package) = nil
          end
          stub_const('EmptyRateProvider', provider_class)

          allow(delivery_method).to receive(:rate_provider_instance).and_return(provider_class.new(delivery_method))

          expect(subject.delivery_rates(package)).to be_empty
        end
      end
    end
  end
end
