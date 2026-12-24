require 'spec_helper'

module Spree
  module Stock
    describe Coordinator, type: :model do
      use_record_fixtures

      subject { Coordinator.new(order) }

      let(:store) { @default_store }
      let(:order) { spree_orders(:draft) }

      context 'packages' do
        it 'builds, prioritizes and estimates' do
          expect(subject).to receive(:build_packages).ordered
          expect(subject).to receive(:prioritize_packages).ordered
          expect(subject).to receive(:estimate_packages).ordered
          subject.packages
        end
      end

      # A proposed package's inventory units belong to no order yet, so the
      # walk-to-an-order fallback answers nil and everything reading the buyer
      # through the package — the packaging tare, the channel and company
      # eligibility rules — silently sees nothing.
      describe 'the package owner' do
        it 'carries the purchase being quoted onto every package' do
          expect(subject.build_packages.map(&:owner)).to all(eq(order))
        end

        it 'carries a cart the same way, before any order exists' do
          cart = spree_carts(:empty)
          Spree::LineItem.create!(quantity: 1, price: 10, cart: cart, order: nil, variant: spree_variants(:shirt))

          owners = Coordinator.new(cart.reload).build_packages.map(&:owner)

          expect(owners).to all(eq(cart))
        end
      end

      # Allocation asks each profile (and the order's channel) about every
      # candidate location, so membership must be read from loaded rows —
      # re-querying per question multiplied with items × locations.
      describe 'query cost' do
        without_record_fixtures

        it 'does not re-query origin-group membership per unit and location' do
          4.times do |index|
            Spree::StockLocation.create!(
              country_code: 'US',
              state_code: 'NY',
              active: true,
              store: store,
              name: "Warehouse #{index} #{SecureRandom.hex(3)}",
              propagate_all_variants: true,
              backorderable_default: true
            )
          end
          Spree::DeliveryMethod.create!(
            name: 'UPS Ground', calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)
          )
          big_order = Spree::Order.create!(
            store: store,
            email: 'buyer@example.com',
            ship_address: Spree::Address.create!(
              first_name: 'John', last_name: 'Doe', address1: '1 Lovely Street', city: 'New York',
              postal_code: '10118', phone: '555-555-0199', country_code: 'US', state_code: 'NY'
            )
          )
          4.times do |index|
            product = Spree::Product.create!(name: "Product #{index}", status: 'active', prices: [{ currency: 'USD', amount: 10 }])
            big_order.line_items.create!(variant: product.default_variant, quantity: 1, price: 10)
          end

          membership_queries = 0
          subscription = ActiveSupport::Notifications.subscribe('sql.active_record') do |*, payload|
            next if payload[:name].to_s.match?(/SCHEMA|TRANSACTION/)

            membership_queries += 1 if payload[:sql].include?('spree_delivery_origin_group_locations')
          end

          Coordinator.new(big_order.reload).packages
          ActiveSupport::Notifications.unsubscribe(subscription)

          # One read per profile is fine; per unit per location is the bug.
          expect(membership_queries).to be < 10
        end
      end

      # Origin groups exist so different warehouses can serve different zones.
      # The destination has to decide which warehouse packs the goods, or the
      # cart allocates to one whose group has no method for the address and
      # drops the item as undeliverable while the other could have shipped it.
      describe 'multi-origin allocation' do
        let(:profile) { store.default_delivery_profile }
        let!(:us_warehouse) do
          Spree::StockLocation.create!(
            country_code: 'US',
            state_code: 'NY',
            active: true,
            backorderable_default: true,
            store: store,
            name: "US #{SecureRandom.hex(3)}",
            propagate_all_variants: true,
            default: true
          )
        end
        let!(:eu_warehouse) do
          Spree::StockLocation.create!(
            country_code: 'NL',
            active: true,
            backorderable_default: true,
            store: store,
            name: "EU #{SecureRandom.hex(3)}",
            propagate_all_variants: true
          )
        end

        let(:us_group) { profile.default_origin_group }
        let(:eu_group) { profile.delivery_origin_groups.create!(name: 'EU Fulfillment') }

        let(:dutch_address) do
          Spree::Address.create!(
            first_name: 'John',
            last_name: 'Doe',
            address1: '1 Lovely Street',
            city: 'Amsterdam',
            postal_code: '1012 AB',
            company: 'Company',
            phone: '555-555-0199',
            country_code: 'NL'
          )
        end
        let(:order) { spree_orders(:draft).tap { |order| order.update!(ship_address: dutch_address) } }

        def zone_with(country_code, origin_group)
          Spree::DeliveryZone.create!(
            name: country_code, store: store, delivery_profile: profile, delivery_origin_group: origin_group
          ).tap { |zone| zone.members.create!(member_type: 'country', country_code: country_code) }
        end

        before do
          # Every method in this setup is zone-bound, as it is for a merchant
          # who split their origins by region — the fixtures' worldwide methods
          # would make the US warehouse look able to deliver anywhere.
          order
          Spree::DeliveryMethod.delete_all

          us_group.stock_locations = [us_warehouse]
          eu_group.stock_locations = [eu_warehouse]

          us_zone = zone_with('US', us_group)
          eu_zone = zone_with('NL', eu_group)

          Spree::DeliveryMethod.create!(
            calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
            name: 'US Standard',
            store: store,
            delivery_profile: profile,
            delivery_origin_group: us_group,
            delivery_zone: us_zone
          )
          Spree::DeliveryMethod.create!(
            calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
            name: 'EU Standard',
            store: store,
            delivery_profile: profile,
            delivery_origin_group: eu_group,
            delivery_zone: eu_zone
          )

          order.variants.each do |variant|
            [us_warehouse, eu_warehouse].each do |location|
              location.stock_level_or_create(variant).adjust_count_on_hand(10)
            end
          end
        end

        it 'allocates from the origin whose group serves the destination' do
          packages = subject.packages

          expect(packages.map { |package| package.stock_location.name }).to eq [eu_warehouse.name]
          expect(packages.first.delivery_rates.map(&:name)).to include('EU Standard')
        end

        it 'backorders from the origin that serves the destination rather than ship nothing from stock on hand' do
          order.variants.each do |variant|
            eu_warehouse.stock_level_or_create(variant).update!(count_on_hand: 0, backorderable: true)
          end

          packages = subject.packages

          expect(packages.map { |package| package.stock_location.name }).to eq [eu_warehouse.name]
          expect(packages.first.quantity(:backordered)).to eq order.line_items.sum(&:quantity)
          expect(packages.first.delivery_rates.map(&:name)).to include('EU Standard')
        end
      end

      describe 'channel-scoped allocation' do
        let!(:warehouse) do
          Spree::StockLocation.create!(
            country_code: 'US',
            state_code: 'NY',
            active: true,
            store: store,
            name: "Warehouse #{SecureRandom.hex(3)}",
            backorderable_default: true,
            propagate_all_variants: true
          )
        end
        let(:channel) { Spree::Channel.create!(name: 'Channel 1', code: 'channel-1', store: store) }

        it 'never allocates from a location the order channel is not served by' do
          channel.stock_locations = [Spree::StockLocation.create!(
            country_code: 'US',
            state_code: 'NY',
            active: true,
            backorderable_default: true,
            propagate_all_variants: false,
            store: store,
            name: "Other #{SecureRandom.hex(3)}"
          )]
          order.update!(channel: channel)

          packages = subject.packages
          expect(packages.map { |package| package.stock_location.id }).not_to include(warehouse.id)
        end

        it 'allocates normally when the channel has no allowlist' do
          order.update!(channel: channel)

          expect(subject.packages).to be_present
        end
      end

      describe '#fulfillments' do
        let(:packages) { [package_of_two(:shirt), package_of_two(:cap)] }

        def package_of_two(variant)
          Package.new(spree_stock_locations(:warehouse)).tap do |package|
            package.add_multiple(Array.new(2) { FulfillmentItem.new(variant: spree_variants(variant), quantity: 1) })
          end
        end

        before { allow(subject).to receive(:packages).and_return(packages) }

        it 'turns packages into fulfillments' do
          fulfillments = subject.fulfillments
          expect(fulfillments.count).to eq packages.count
          expect(fulfillments).to all(be_a(Fulfillment))
        end

        it "puts the order's ship address on the fulfillments" do
          fulfillments = subject.fulfillments
          fulfillments.each { |fulfillment| expect(fulfillment.address).to eq order.ship_address }
        end

        it 'is still returned by the deprecated #shipments' do
          expect(Spree::Deprecation).to receive(:warn).with(/Coordinator#shipments is deprecated/)
          expect(subject.shipments.count).to eq packages.count
        end
      end

      # A checkout's hold promises the shelf to that buyer, so another cart
      # allocates around it rather than to units it cannot have.
      describe 'units other checkouts hold' do
        let(:variant) { spree_products(:shirt).default_variant }
        let(:first_level) do
          stock_level_at(Spree::StockLocation.create!(
                           name: 'Location 5',
                           country_code: 'US',
                           state_code: 'NY',
                           active: true,
                           propagate_all_variants: false,
                           store: store,
                           backorderable_default: false
                         ), 5)
        end
        let(:second_level) do
          stock_level_at(Spree::StockLocation.create!(
                           name: 'Location 6',
                           country_code: 'US',
                           state_code: 'NY',
                           active: true,
                           propagate_all_variants: false,
                           store: store,
                           backorderable_default: false
                         ), 3)
        end
        let(:cart) { spree_carts(:empty) }

        before do
          # Origins come back in no particular order; these examples need the older one first.
          allow_any_instance_of(described_class).to receive(:candidate_stock_locations).and_wrap_original do |original|
            original.call.sort_by(&:id)
          end
          Spree::StockLocation.where.not(id: [first_level.stock_location_id, second_level.stock_location_id]).update_all(active: false)
          Spree::LineItem.create!(price: 10, cart: cart, order: nil, variant: variant, quantity: 1)
          other_cart = spree_carts(:other_empty)
          other_line = Spree::LineItem.create!(price: 10, cart: other_cart, order: nil, variant: variant, quantity: 5)
          Spree::StockReservation.create!(
            cart: other_cart, line_item: other_line, stock_level: first_level, quantity: 5, expires_at: 10.minutes.from_now
          )
        end

        def stock_level_at(location, count)
          location.stock_level_or_create(variant).tap do |level|
            level.update!(backorderable: false)
            level.set_count_on_hand(count)
          end
        end

        def allocated_locations
          described_class.new(cart.reload).allocated_packages.select { |package| package.on_hand.any? }.map(&:stock_location)
        end

        it 'packs from a location that still has the units free' do
          stub_store_preferences(store, stock_reservations_enabled: true)

          expect(allocated_locations).to eq([second_level.stock_location])
        end

        it "packs a placed order's replacements without waiting on checkouts" do
          stub_store_preferences(store, stock_reservations_enabled: true)
          order = spree_orders(:empty)
          Spree::LineItem.create!(price: 10, order: order, variant: variant, quantity: 1)
          order.update_columns(completed_at: Time.current)

          packed = described_class.new(order.reload).allocated_packages.select { |package| package.on_hand.any? }

          expect(packed.map(&:stock_location)).to eq([first_level.stock_location])
        end

        it 'ignores holds while checkout holds are off' do
          stub_store_preferences(store, stock_reservations_enabled: false)

          expect(allocated_locations).to eq([first_level.stock_location])
        end
      end

      context 'build packages' do
        without_record_fixtures

        let!(:stock_location1) do
          Spree::StockLocation.create!(
            name: 'Location 7',
            country_code: 'US',
            state_code: 'NY',
            active: true,
            propagate_all_variants: false,
            backorderable_default: false
          )
        end
        let!(:stock_location2) do
          Spree::StockLocation.create!(
            name: 'Location 8',
            country_code: 'US',
            state_code: 'NY',
            active: true,
            propagate_all_variants: false,
            backorderable_default: false
          )
        end
        let!(:product) do
          Spree::Product.create!(
            name: 'Product 1',
            sku: 'PRODUCT-1',
            status: 'active',
            prices: [{ currency: 'USD', amount: 19.99 }]
          )
        end

        let!(:order) do
          [stock_location1, stock_location2].each do |location|
            location.stock_level_or_create(product.default_variant).adjust_count_on_hand(1)
          end
          Spree::Order.create!(store: store, email: 'buyer@example.com').tap do |order|
            order.line_items.create!(variant: product.default_variant, quantity: 2, price: 10)
          end
        end

        it 'builds a package for every stock location' do
          expect(subject.build_packages.count).to eq(StockLocation.count)
        end

        it 'allocates every line when two lines share a variant' do
          product.stock_levels.each { |stock_level| stock_level.update!(count_on_hand: 10) }
          second = Spree::LineItem.create!(price: 10, order: order, variant: product.default_variant, quantity: 3)

          allocated = Hash.new(0)
          described_class.new(order.reload).packages.flat_map(&:contents).each do |item|
            allocated[item.inventory_unit.line_item_id] += item.quantity
          end

          expect(allocated).to eq(order.line_items.first.id => 2, second.id => 3)
        end

        context 'missing stock items in stock location' do
          let!(:another_location) do
            Spree::StockLocation.create!(
              name: 'Location 9',
              country_code: 'US',
              state_code: 'NY',
              active: true,
              backorderable_default: true,
              propagate_all_variants: false
            )
          end

          it 'builds packages only for valid stock locations' do
            expect(subject.build_packages.count).to eq(StockLocation.count - 1)
          end
        end
      end
    end
  end
end
