require 'spec_helper'

module Spree
  describe StockLocations::StockLevels::Create do
    use_record_fixtures :catalog

    subject { described_class }

    let!(:stock_location) { spree_stock_locations(:shop) }
    let!(:unrelated_variant) { spree_variants(:large_mug) }
    let(:result) { subject.call(stock_location: stock_location) }
    let(:stock_location_class) { stock_location.class }
    let(:store_variants) { Spree::Variant.where(product: @default_store.products) }

    describe '#call' do
      let(:time_current) { Time.local(1990) }

      context 'with prepared stock levels' do
        context 'with stock levels in the db' do
          before do
            subject.call(stock_location: stock_location)
            stock_location.stock_levels.reload.sample.delete
          end

          it 'inserts stock levels without duplicates' do
            expect { result }.to change { stock_location.stock_levels.count }.by(1)
            expect(stock_location.stock_levels.count).to eq(store_variants.count)
          end
        end

        context 'without stock levels in the db' do
          before do
            # Delete all stock_location.stock_levels to start counting from 0.
            stock_location.stock_levels.unscope(:where).delete_all
          end

          let(:created_stock_level) { stock_location.stock_levels.find_by(variant_id: unrelated_variant.id) }
          let(:created_stock_level_attrs) do
            created_stock_level.attributes.values_at(
              'stock_location_id', 'variant_id', 'backorderable', 'created_at', 'updated_at'
            )
          end

          it 'inserts the stock location stock levels' do
            expect { result }.to change { stock_location.stock_levels.count }.from(0).to(store_variants.count)
          end

          it 'sets the stock location data necessary for the inserted stock levels' do
            travel_to(time_current) do
              result
              expect(created_stock_level_attrs).to(
                eq([
                     stock_location.id,
                     unrelated_variant.id,
                     stock_location.backorderable_default,
                     time_current,
                     time_current
                   ])
              )
            end
          end

          it 'invalidates the Variant cache' do
            travel_to(1.hour.from_now) do
              expect { result }.to change { unrelated_variant.reload.updated_at }
            end
          end
        end
      end

      # Propagation writes rows with insert_all, which skips validations, so
      # the scope itself has to keep them inside what the location may stock.
      context 'with variants the location may not stock' do
        let!(:foreign) do
          Spree::Variant.create!(
            sku: 'SKU-1',
            prices: [{ currency: 'USD', amount: 19.99 }],
            product: Spree::Product.create!(name: 'Product 1', sku: 'PRODUCT-1', status: 'active', prices: [{ currency: 'USD', amount: 19.99 }],
                                            store: spree_stores(:other))
          )
        end

        before { stock_location.stock_levels.unscope(:where).delete_all }

        it "leaves another store's variants alone" do
          result

          expect(stock_location.stock_levels.where(variant_id: foreign.id)).to be_empty
        end

        it "stocks only the seller's own variants in a seller's location" do
          seller = Spree::Seller.create!(name: 'Seller 1', store: stock_location.store)
          own = Spree::Variant.create!(
            sku: 'SKU-2',
            prices: [{ currency: 'USD', amount: 19.99 }],
            product: spree_products(:shirt).tap { |product| product.update!(seller: seller) }
          )
          stock_location.stock_levels.unscope(:where).delete_all
          stock_location.update_columns(seller_id: seller.id)

          result

          expect(stock_location.stock_levels.pluck(:variant_id)).to match_array(own.product.variants.ids)
        end
      end

      context 'without prepared stock levels' do
        before { Spree::Variant.delete_all }

        it 'does not insert stock levels' do
          expect(stock_location.stock_levels).not_to receive(:insert_all)
          result
        end
      end
    end
  end
end
