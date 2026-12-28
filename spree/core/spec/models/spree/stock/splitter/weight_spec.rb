require 'spec_helper'

module Spree
  module Stock
    module Splitter
      describe Weight, type: :model do
        subject(:result) do
          described_class.new(packer).split(packages)
        end

        let(:packer) { Packer.new(Spree::StockLocation.new(name: 'Warehouse'), []) }
        let(:packages) { [package] }
        let(:package) { Package.new(packer.stock_location) }

        let(:heavy_variant) { Spree::Variant.new(weight: 100) }
        let(:variant) { Spree::Variant.new(weight: 49) }

        def build_units(count, variant)
          Array.new(count) { Spree::FulfillmentItem.new(variant: variant, quantity: 1) }
        end

        context 'with packages that can be reduced' do
          before do
            package.add_multiple(build_units(2, heavy_variant))
            package.add_multiple(build_units(4, variant))
            package.add_multiple(build_units(2, heavy_variant))
          end

          it 'splits and keeps splitting until all packages are underweight' do
            expect(result.size).to eq 4

            result.each do |pack|
              expect(pack.weight).to be <= described_class.threshold
            end
          end
        end

        context 'with packages that can not be reduced' do
          let(:variant) { Spree::Variant.new(weight: 200) }

          before do
            package.add_multiple(build_units(2, variant))
          end

          it 'handles packages that can not be reduced' do
            # formula: (2*200) / 150
            expect(result.size).to eq 2
          end
        end

        context 'with multiple packages' do
          let(:packages) { [package, package1] }
          let(:package1) { Package.new(packer.stock_location) }

          before do
            package.add_multiple(build_units(2, heavy_variant))
            package.add_multiple(build_units(4, variant))

            package1.add_multiple(build_units(2, variant))
            package1.add_multiple(build_units(4, heavy_variant))
          end

          it 'splits and keeps splitting until all packages are underweight' do
            # formula: [2*100 + 4*49] [2*49, 4*100]
            # first package was splited to 3, 2nd to 4
            expect(result.size).to eq 7

            result.each do |pack|
              expect(pack.weight).to be <= described_class.threshold
            end
          end
        end
      end
    end
  end
end
