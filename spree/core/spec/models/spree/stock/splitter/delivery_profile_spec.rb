require 'spec_helper'

module Spree
  module Stock
    module Splitter
      describe DeliveryProfile, type: :model do
        use_record_fixtures

        subject(:result) { described_class.new(packer).split([package]) }

        let(:store) { @default_store }
        let(:packer) { Packer.new(Spree::StockLocation.new(name: 'Warehouse'), []) }
        let(:package) { Package.new(packer.stock_location) }

        let(:standard) { Spree::DeliveryProfiles::Shipping.create!(name: 'Delivery Profile 1', store: store) }
        let(:oversized) { Spree::DeliveryProfiles::Shipping.create!(name: 'Delivery Profile 2', store: store) }

        it 'keeps one package per profile' do
          product = spree_products(:shirt).tap { |product| product.update!(delivery_profile: standard) }
          a = Spree::Variant.create!(sku: 'SKU-1', prices: [{ currency: 'USD', amount: 19.99 }], product: product)
          b = Spree::Variant.create!(
            sku: 'SKU-2',
            prices: [{ currency: 'USD', amount: 19.99 }],
            product: product,
            delivery_profile: oversized
          )

          package.add(Spree::FulfillmentItem.new(variant: a, quantity: 1))
          package.add(Spree::FulfillmentItem.new(variant: b, quantity: 1))

          expect(result.size).to eq(2)
          expect(result.map(&:delivery_profile)).to contain_exactly(standard, oversized)
        end

        it 'keeps variants sharing a profile in one package' do
          product = spree_products(:shirt).tap { |product| product.update!(delivery_profile: standard) }
          a = Spree::Variant.create!(sku: 'SKU-3', prices: [{ currency: 'USD', amount: 19.99 }], product: product)
          b = Spree::Variant.create!(sku: 'SKU-4', prices: [{ currency: 'USD', amount: 19.99 }], product: product)

          package.add(Spree::FulfillmentItem.new(variant: a, quantity: 1))
          package.add(Spree::FulfillmentItem.new(variant: b, quantity: 1))

          expect(result.size).to eq(1)
        end

        # The memoisation used to be keyed on product_id, so the second seller
        # on a shared product was packed and priced with the first seller's
        # shipping configuration.
        it 'does not give one seller another seller\'s shipping configuration' do
          seller = spree_sellers(:northwind)
          other_seller = spree_sellers(:lakeside)
          product = spree_products(:shirt).tap { |product| product.update!(delivery_profile: standard) }

          mine = Spree::Variant.create!(
            sku: 'SKU-5',
            prices: [{ currency: 'USD', amount: 19.99 }],
            product: product,
            seller: seller,
            delivery_profile: standard
          )
          theirs = Spree::Variant.create!(
            sku: 'SKU-6',
            prices: [{ currency: 'USD', amount: 19.99 }],
            product: product,
            seller: other_seller,
            delivery_profile: oversized
          )

          package.add(Spree::FulfillmentItem.new(variant: mine, quantity: 1))
          package.add(Spree::FulfillmentItem.new(variant: theirs, quantity: 1))

          expect(result.size).to eq(2)
          expect(result.map(&:delivery_profile)).to contain_exactly(standard, oversized)
        end
      end
    end
  end
end
