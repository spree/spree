require 'spec_helper'

module Spree
  module Stock
    describe Prioritizer, type: :model do
      let(:variant) { Spree::Variant.new(sku: 'SKU-1', weight: 25.0) }
      let(:stock_location) do
        Spree::StockLocation.new(
          name: 'Location 1',
          country_code: 'US',
          state_code: 'NY',
          active: true,
          backorderable_default: true,
          propagate_all_variants: false
        )
      end

      def inventory_units
        @inventory_units ||= []
      end

      def build_inventory_unit
        # Units are told apart by the fulfillment they are in, so each has its own.
        Spree::FulfillmentItem.new(
          variant: variant,
          line_item: Spree::LineItem.new(quantity: 1),
          fulfillment: Spree::Fulfillment.new,
          quantity: 1
        ).tap do |unit|
          inventory_units << unit
        end
      end

      def pack
        package = Package.new(stock_location)
        yield(package) if block_given?
        package
      end

      describe 'deliverability' do
        let(:other_location) do
          Spree::StockLocation.new(
            name: 'Location 2',
            country_code: 'US',
            state_code: 'NY',
            active: true,
            backorderable_default: true,
            propagate_all_variants: false
          )
        end

        def deliverable_only(*deliverable_packages)
          estimator = instance_double(Estimator)
          allow(estimator).to receive(:deliverable?) { |package| deliverable_packages.include?(package) }
          estimator
        end

        it 'fills the units from an origin that can deliver rather than the first one offered' do
          2.times { build_inventory_unit }

          undeliverable = pack { |package| inventory_units.each { |unit| package.add unit } }
          deliverable = Package.new(other_location).tap do |package|
            inventory_units.each { |unit| package.add unit }
          end

          packages = Prioritizer.new([undeliverable, deliverable],
                                     estimator: deliverable_only(deliverable)).prioritized_packages

          expect(packages).to eq [deliverable]
          expect(packages.first.quantity).to eq 2
        end

        it 'backorders from an origin that can deliver rather than take stock on hand from one that cannot' do
          2.times { build_inventory_unit }

          undeliverable = pack { |package| inventory_units.each { |unit| package.add unit } }
          deliverable = Package.new(other_location).tap do |package|
            inventory_units.each { |unit| package.add unit, :backordered }
          end

          packages = Prioritizer.new([undeliverable, deliverable],
                                     estimator: deliverable_only(deliverable)).prioritized_packages

          expect(packages).to eq [deliverable]
          expect(packages.first.quantity(:backordered)).to eq 2
        end

        it 'leaves a unit the origins that can deliver cannot supply with the origin that holds it' do
          2.times { build_inventory_unit }
          covered, uncovered = inventory_units

          undeliverable = pack { |package| inventory_units.each { |unit| package.add unit } }
          deliverable = Package.new(other_location).tap { |package| package.add covered, :backordered }

          packages = Prioritizer.new([undeliverable, deliverable],
                                     estimator: deliverable_only(deliverable)).prioritized_packages

          expect(packages).to eq [deliverable, undeliverable]
          expect(deliverable.contents.map(&:inventory_unit)).to eq [covered]
          expect(undeliverable.contents.map(&:inventory_unit)).to eq [uncovered]
        end

        it 'keeps the order it was given between origins that can both deliver' do
          2.times { build_inventory_unit }

          first = pack { |package| package.add inventory_units.first }
          second = Package.new(other_location).tap { |package| package.add inventory_units.last }

          packages = Prioritizer.new([first, second],
                                     estimator: deliverable_only(first, second)).prioritized_packages

          expect(packages).to eq [first, second]
        end

        it 'leaves the order alone without an estimator to ask' do
          build_inventory_unit
          first = pack { |package| package.add inventory_units.first }
          second = Package.new(other_location).tap { |package| package.add inventory_units.first }

          expect(Prioritizer.new([first, second]).prioritized_packages).to eq [first]
        end
      end

      it 'keeps a single package' do
        package1 = pack do |package|
          package.add build_inventory_unit
          package.add build_inventory_unit
        end

        packages = [package1]
        prioritizer = Prioritizer.new(packages)
        packages = prioritizer.prioritized_packages
        expect(packages.size).to eq 1
      end

      it 'removes duplicate packages' do
        package1 = pack do |package|
          package.add build_inventory_unit
          package.add build_inventory_unit
        end

        package2 = pack do |package|
          package.add inventory_units.first
          package.add inventory_units.last
        end

        packages = [package1, package2]
        prioritizer = Prioritizer.new(packages)
        packages = prioritizer.prioritized_packages
        expect(packages.size).to eq 1
      end

      it 'split over 2 packages' do
        package1 = pack do |package|
          package.add build_inventory_unit
        end
        package2 = pack do |package|
          package.add build_inventory_unit
        end

        packages = [package1, package2]
        prioritizer = Prioritizer.new(packages)
        packages = prioritizer.prioritized_packages
        expect(packages.size).to eq 2
      end

      it '1st has some, 2nd has remaining' do
        5.times { build_inventory_unit }

        package1 = pack do |package|
          2.times { |i| package.add inventory_units[i] }
        end
        package2 = pack do |package|
          5.times { |i| package.add inventory_units[i] }
        end

        packages = [package1, package2]
        prioritizer = Prioritizer.new(packages)
        packages = prioritizer.prioritized_packages
        expect(packages.count).to eq 2
        expect(packages[0].quantity).to eq 2
        expect(packages[1].quantity).to eq 3
      end

      it '1st has backorder, 2nd has some' do
        5.times { build_inventory_unit }

        package1 = pack do |package|
          5.times { |i| package.add inventory_units[i], :backordered }
        end
        package2 = pack do |package|
          2.times { |i| package.add inventory_units[i] }
        end

        packages = [package1, package2]
        prioritizer = Prioritizer.new(packages)
        packages = prioritizer.prioritized_packages

        expect(packages[0].quantity(:backordered)).to eq 3
        expect(packages[1].quantity(:on_hand)).to eq 2
      end

      it '1st has backorder, 2nd has all' do
        5.times { build_inventory_unit }

        package1 = pack do |package|
          3.times { |i| package.add inventory_units[i], :backordered }
        end
        package2 = pack do |package|
          5.times { |i| package.add inventory_units[i] }
        end

        packages = [package1, package2]
        prioritizer = Prioritizer.new(packages)
        packages = prioritizer.prioritized_packages
        expect(packages[0]).to eq package2
        expect(packages[1]).to be_nil
        expect(packages[0].quantity(:backordered)).to eq 0
        expect(packages[0].quantity(:on_hand)).to eq 5
      end
    end
  end
end
