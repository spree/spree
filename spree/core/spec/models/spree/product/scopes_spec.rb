require 'spec_helper'

describe 'Product scopes', type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let!(:product) { spree_products(:shirt) }

  describe '#available' do
    context 'when discontinued' do
      let!(:discontinued_product) { spree_products(:cap).tap { |product| product.update!(status: 'archived') } }

      it { expect(Spree::Product.available).not_to include(discontinued_product) }
    end

    context 'when not discontinued' do
      let!(:product_2) { spree_products(:cap).tap { |product| product.product_publications.first.update!(unpublished_at: 1.day.from_now) } }

      it { expect(Spree::Product.available).to include(product_2) }
    end

    context 'when not available' do
      let!(:unavailable_product) { spree_products(:cap).tap { |product| product.update!(status: 'draft') } }

      it { expect(Spree::Product.available).not_to include(unavailable_product) }
    end

    context 'different currency' do
      let!(:price_eur) { Spree::Price.create!(amount: 19.99, variant: product.default_variant, currency: 'EUR') }
      let!(:product_2) { spree_products(:cap) }

      it { expect(Spree::Product.available(nil, 'EUR')).to include(product) }
      it { expect(Spree::Product.available(nil, 'EUR')).not_to include(product_2) }
    end
  end

  context 'A product assigned to parent and child taxons' do
    before do
      @parent_category = Spree::Category.create!(name: 'Parent')
      @child_category = Spree::Category.create!(name: 'Child 1', parent: @parent_category)
      @parent_category.reload # Need to reload for descendents to show up

      product.categories << @parent_category
      product.categories << @child_category
    end

    it 'calling Product.in_taxon returns products in child taxons' do
      product.categories -= [@child_category]
      expect(product.categories.count).to eq(1)

      expect(Spree::Product.in_taxon(@parent_category)).to include(product)
    end

    it 'calling Product.in_taxon should not return duplicate records' do
      expect(Spree::Product.in_taxon(@parent_category).to_a.size).to eq(1)
    end

    it 'calling Product.in_taxon with a prefixed ID, as a filter does' do
      expect(Spree::Product.in_taxon(@parent_category.prefixed_id)).to include(product)
      expect(Spree::Product.in_taxon('ctg_unknown')).to be_empty
    end

    context 'returns correct products for category' do
      let(:other_category) { Spree::Category.create!(name: 'Category 3', products: [product]) }
      let!(:product_2) { spree_products(:cap).tap { |product| product.update!(categories: [@child_category, other_category]) } }

      it 'includes all products in the category' do
        expect(Spree::Product.in_taxon(@child_category)).to include(product, product_2)
        expect(Spree::Product.in_taxon(other_category)).to include(product, product_2)
      end
    end
  end

  describe '#in_collection (flat — no hierarchy)' do
    let!(:collection_a) { Spree::Collection.create!(name: 'Collection 1', store: store) }
    let!(:collection_b) { Spree::Collection.create!(name: 'Collection 2', store: store) }
    let!(:product_a) { spree_products(:cap) }
    let!(:product_b) { spree_products(:belt) }

    before do
      Spree::ProductCollection.create!(collection: collection_a, product: product_a, source: 'manual')
      Spree::ProductCollection.create!(collection: collection_b, product: product_b, source: 'manual')
    end

    it 'returns only products directly in the collection' do
      expect(Spree::Product.in_collection(collection_a)).to contain_exactly(product_a)
    end

    it 'accepts a prefixed id string' do
      expect(Spree::Product.in_collection(collection_a.prefixed_id)).to contain_exactly(product_a)
    end

    it 'returns none for an unknown collection' do
      expect(Spree::Product.in_collection('coll_nope')).to be_empty
    end
  end

  context '#search_by_name' do
    without_record_fixtures

    let!(:product) { create_product(name: 'Product', sku: 'PRODUCT') }
    let!(:first_product) { create_product(sku: 'PRODUCT-1', name: 'First product') }
    let!(:second_product) { create_product(sku: 'PRODUCT-2', name: 'Second product') }
    let!(:third_product) { create_product(sku: 'PRODUCT-3', name: 'Other second product') }

    it 'finds products whose name contains the phrase, whatever its case', :aggregate_failures do
      result = Spree::Product.search_by_name('First').to_a
      expect(result).to include(first_product)
      expect(result.count).to eq(1)

      result = Spree::Product.search_by_name('product').to_a
      expect(result).to include(product, first_product, second_product, third_product)
      expect(result.count).to eq(4)

      result = Spree::Product.search_by_name('Second').to_a
      expect(result).to include(second_product, third_product)
      expect(result.count).to eq(2)
    end
  end

  context '#ascend_by_taxons_min_position' do
    subject(:ordered_products) { Spree::Product.ascend_by_taxons_min_position(taxons) }

    let(:taxons) { [parent_category, child_taxon_1, child_taxon_2, child_taxon_1_1, child_taxon_2_1] }

    let(:parent_category) { Spree::Category.create!(name: 'Category 4') }

    let(:child_taxon_1) { Spree::Category.create!(name: 'Category 5', parent: parent_category) }
    let(:child_taxon_1_1) { Spree::Category.create!(name: 'Category 6', parent: child_taxon_1) }

    let(:child_taxon_2) { Spree::Category.create!(name: 'Category 7', parent: parent_category) }
    let(:child_taxon_2_1) { Spree::Category.create!(name: 'Category 8', parent: child_taxon_2) }

    let!(:product_1) { spree_products(:cap) }
    let!(:classification_1_1) { Spree::ProductCategory.create!(position: 5, product: product_1, category: parent_category) }
    let!(:classification_1_2) { Spree::ProductCategory.create!(position: 4, product: product_1, category: child_taxon_1_1) }

    let!(:product_2) { spree_products(:belt) }
    let!(:classification_2_1) { Spree::ProductCategory.create!(position: 1, product: product_2, category: parent_category) }
    let!(:classification_2_2) { Spree::ProductCategory.create!(position: 2, product: product_2, category: child_taxon_2_1) }

    let!(:product_3) { spree_products(:scarf) }
    let!(:classification_3_1) { Spree::ProductCategory.create!(position: 3, product: product_3, category: child_taxon_1) }
    let!(:classification_3_2) { Spree::ProductCategory.create!(position: 4, product: product_3, category: child_taxon_2_1) }

    let!(:product_4) { spree_products(:gloves) }
    let!(:classification_4_1) { Spree::ProductCategory.create!(position: 2, product: product_4, category: child_taxon_2) }

    # Shares position 1 with product_2 and has the higher id, which breaks the tie.
    let!(:product_5) { spree_products(:coat) }
    let!(:classification_5_1) { Spree::ProductCategory.create!(position: 1, product: product_5, category: child_taxon_1_1) }

    let!(:product_6) { spree_products(:tee) }
    let!(:classification_6_1) { Spree::ProductCategory.create!(position: 6, product: product_6, category: child_taxon_2) }
    let!(:classification_6_2) { Spree::ProductCategory.create!(position: 3, product: product_6, category: child_taxon_1) }

    before do
      other_category = Spree::Category.create!(name: 'Category 9')
      spree_products(:vest, :boots, :socks).each { |product| product.categories << other_category }
    end

    it 'orders products by ascending taxons minimum position' do
      expect(ordered_products).to eq(
        [
          product_2, product_5, # position: 1
          product_4,            # position: 2
          product_6, product_3, # position: 3
          product_1             # position: 4
        ]
      )
    end
  end

  describe '#price_between / #price_gte / #price_lte' do
    let(:cap) { spree_products(:cap) }
    let(:products) { Spree::Product.where(id: [product.id, cap.id]) }

    before do
      product.default_variant.set_price('USD', 20)
      cap.default_variant.set_price('USD', 50)
    end

    it 'filters on both bounds without the caller joining prices', :aggregate_failures do
      expect(products.price_gte(50)).to contain_exactly(cap)
      expect(products.price_lte(20)).to contain_exactly(product)
      expect(products.price_between(20, 50)).to contain_exactly(product, cap)
    end

    it 'returns a product once, and only when one price meets both bounds', :aggregate_failures do
      second = create_variant(product: product)
      second.set_price('USD', 60)

      expect(products.price_gte(10).where(id: product.id).to_a).to eq([product])
      expect(products.price_gte(30).price_lte(55)).to contain_exactly(cap)
    end

    it 'ignores other currencies and price lists, whose prices a listing does not show', :aggregate_failures do
      product.default_variant.set_price('EUR', 500)
      trade = Spree::PriceList.create!(store: store, name: 'Trade')
      Spree::Price.create!(variant: product.default_variant, currency: 'USD', amount: 1, price_list: trade)

      expect(products.price_gte(100)).to be_empty
      expect(products.price_lte(5)).to be_empty
    end

    it 'leaves the currency the products were asked for in place' do
      product.default_variant.set_price('EUR', 18)

      expect(products.available(nil, 'EUR').price_gte(10)).to contain_exactly(product)
    end

    it 'combines with filters on the SKU of the default variant and of any variant', :aggregate_failures do
      product.default_variant.update!(sku: 'FACE')
      create_variant(product: product).update!(sku: 'OTHER')

      expect(products.ransack(default_variant_sku_eq: 'OTHER', price_gte: 10).result).to be_empty
      expect(products.ransack(default_variant_sku_eq: 'FACE', variants_sku_eq: 'OTHER', price_gte: 10).result).to contain_exactly(product)
    end

    it 'takes bounds no price can reach', :aggregate_failures do
      expect(products.price_gte('1e1000000000000000000')).to be_empty
      expect(products.price_lte('1e1000000000000000000')).to contain_exactly(product, cap)
      expect(products.price_lte('-1e1000000000000000000')).to be_empty
    end

    it 'combines with price sorting' do
      expect(products.price_gte(10).descend_by_price.to_a).to eq([cap, product])
    end
  end

  describe '#in_stock / #out_of_stock' do
    let!(:in_stock_product) do
      spree_products(:cap).tap do |p|
        p.stock_levels.update_all(count_on_hand: 10, backorderable: false)
      end
    end

    let!(:backorderable_product) do
      spree_products(:belt).tap do |p|
        p.stock_levels.update_all(count_on_hand: 0, backorderable: true)
      end
    end

    let!(:out_of_stock_product) do
      spree_products(:scarf).tap do |p|
        p.stock_levels.update_all(count_on_hand: 0, backorderable: false)
      end
    end

    describe '#in_stock' do
      it 'returns products with stock on hand' do
        expect(Spree::Product.in_stock).to include(in_stock_product)
      end

      it 'returns backorderable products' do
        expect(Spree::Product.in_stock).to include(backorderable_product)
      end

      it 'excludes products with no stock and not backorderable' do
        expect(Spree::Product.in_stock).not_to include(out_of_stock_product)
      end

      it 'returns all products when called with false (no filtering)' do
        result = Spree::Product.in_stock(false)
        expect(result).to include(in_stock_product, backorderable_product, out_of_stock_product)
      end

      it 'returns all products when called with "0" (Ransack skip)' do
        result = Spree::Product.in_stock('0')
        expect(result).to include(in_stock_product, backorderable_product, out_of_stock_product)
      end

      # Regression test for SD-1439 ambiguous column name: count_on_hand
      it 'can be chained with other scopes without error' do
        expect { Spree::Product.in_stock.in_stock_or_backorderable.count }.not_to raise_error
      end
    end

    context 'with products stocked in several variants or locations' do
      let(:two_variants) { spree_products(:mug) }
      let(:two_locations) { in_stock_product }
      let(:stocked_products) { Spree::Product.where(id: [two_variants.id, two_locations.id]) }

      before do
        two_locations.stock_levels.update_all(backorderable: true)
        two_locations.default_variant.prices.update_all(amount: 10)
        two_locations.default_variant.stock_levels.create!(
          stock_location: create_stock_location(name: 'Second warehouse', store: store), count_on_hand: 5, backorderable: true
        )
      end

      it 'returns and counts each product once', :aggregate_failures do
        %i[in_stock in_stock_or_backorderable backorderable].each do |scope|
          products = stocked_products.public_send(scope)

          expect(products.to_a).to contain_exactly(two_variants, two_locations)
          expect(products.count).to eq(2)
        end
      end

      it 'combines with price sorting, distinct and pagination', :aggregate_failures do
        expect(stocked_products.in_stock.ascend_by_price.limit(1).offset(1).to_a).to eq([two_variants])
        expect(stocked_products.in_stock.descend_by_price.distinct.to_a).to eq([two_variants, two_locations])
      end
    end

    describe '#out_of_stock' do
      it 'returns products with no stock and not backorderable' do
        expect(Spree::Product.out_of_stock).to include(out_of_stock_product)
      end

      it 'excludes in-stock products' do
        expect(Spree::Product.out_of_stock).not_to include(in_stock_product)
      end

      it 'excludes backorderable products' do
        expect(Spree::Product.out_of_stock).not_to include(backorderable_product)
      end
    end
  end

  describe '.by_best_selling' do
    let!(:product_1) { spree_products(:cap).tap { |product| product.update!(name: 'Product 1') } }
    let!(:product_2) { spree_products(:belt).tap { |product| product.update!(name: 'Product 2') } }
    let!(:product_3) { spree_products(:scarf).tap { |product| product.update!(name: 'Product 3') } }
    let!(:product_4) { spree_products(:gloves).tap { |product| product.update!(name: 'Product 4') } }
    let(:test_product_ids) { [product_1.id, product_2.id, product_3.id, product_4.id] }

    def sell(product, price:, completed_at: Time.current)
      order = Spree::Order.create!(
        customer: spree_customers(:jane),
        email: 'jane@example.com',
        store: store,
        status: completed_at ? 'placed' : 'draft',
        completed_at: completed_at
      )
      Spree::LineItem.create!(order: order, variant: product.default_variant, quantity: 1, price: price, pre_tax_amount: price)
    end

    def refresh_all_metrics!
      [product_1, product_2, product_3, product_4].each do |p|
        Spree::Products::RefreshMetricsJob.new.perform(p.id)
      end
    end

    context 'with completed orders' do
      before do
        # Product 2: 3 units sold (3 orders x 1 quantity each)
        3.times { sell(product_2, price: 100) }

        # Product 1: 2 units sold (2 orders x 1 quantity each)
        2.times { sell(product_1, price: 100) }

        # Product 3: 1 unit sold (1 order x 1 quantity)
        sell(product_3, price: 150)

        # Product 4: no completed orders

        refresh_all_metrics!
      end

      it 'orders products by units sold, best sellers first unless asked otherwise', :aggregate_failures do
        products = store.products.where(id: test_product_ids)

        expect(products.by_best_selling.map(&:name)).to eq(['Product 2', 'Product 1', 'Product 3', 'Product 4'])
        expect(products.by_best_selling(:asc).map(&:name)).to eq(['Product 4', 'Product 3', 'Product 1', 'Product 2'])
      end
    end

    context 'when products have same units_sold_count' do
      before do
        # Both products have 2 units sold, but different revenue
        # Product 1: 2 units, lower revenue
        2.times { sell(product_1, price: 100) }

        # Product 2: 2 units, higher revenue
        2.times { sell(product_2, price: 150) }

        refresh_all_metrics!
      end

      it 'uses revenue as secondary sort criteria' do
        products = store.products.where(id: test_product_ids).by_best_selling
        # Both have 2 units sold, but product_2 has higher revenue
        expect(products.first.name).to eq('Product 2')
        expect(products.second.name).to eq('Product 1')

        product_1_store_product = product_1.reload
        product_2_store_product = product_2.reload

        expect(product_2_store_product.revenue).to be > product_1_store_product.revenue
      end
    end

    context 'with multiple orders containing multiple line items' do
      before do
        # Product 1: 5 units sold across 2 orders (quantity 3 + quantity 2)
        order1 = Spree::Order.create!(customer: spree_customers(:jane), store: store)
        Spree::LineItem.create!(order: order1, variant: product_1.default_variant, price: 50, quantity: 3)
        order1.update!(completed_at: Time.current)

        order2 = Spree::Order.create!(customer: spree_customers(:jane), store: store)
        Spree::LineItem.create!(order: order2, variant: product_1.default_variant, price: 50, quantity: 2)
        order2.update!(completed_at: Time.current)

        # Product 2: 4 units sold in 1 order (quantity 4)
        order3 = Spree::Order.create!(customer: spree_customers(:jane), store: store)
        Spree::LineItem.create!(order: order3, variant: product_2.default_variant, price: 100, quantity: 4)
        order3.update!(completed_at: Time.current)

        refresh_all_metrics!
      end

      it 'ranks by total units sold across all orders' do
        products = store.products.where(id: test_product_ids).by_best_selling

        product_1_store_product = product_1.reload
        product_2_store_product = product_2.reload

        # Product 1: 3 + 2 = 5 units sold
        expect(product_1_store_product.units_sold_count).to eq(5)
        # Product 2: 4 units sold
        expect(product_2_store_product.units_sold_count).to eq(4)

        # Product 1 should rank first because it has more units sold (5 vs 4)
        expect(products.first.name).to eq('Product 1')
        expect(products.second.name).to eq('Product 2')
      end
    end

    context 'with products having only pending orders (no completed_at)' do
      before do
        # Product 1: 2 units sold (2 completed orders)
        2.times { sell(product_1, price: 100) }

        # Product 2: 1 pending order (no completed_at) - should not be counted
        sell(product_2, price: 10, completed_at: nil)

        # Product 3: 2 pending orders (not counted) + 1 completed order (1 unit)
        2.times { sell(product_3, price: 10, completed_at: nil) }
        sell(product_3, price: 100)

        # Product 4: no orders at all

        refresh_all_metrics!
      end

      it 'includes products with only pending orders with units_sold_count = 0' do
        products = store.products.where(id: test_product_ids).by_best_selling

        # All products should be included
        expect(products.length).to eq(4)

        product_1_sp = product_1.reload
        product_2_sp = product_2.reload
        product_3_sp = product_3.reload
        product_4_sp = product_4.reload

        # Product 2 has pending orders but no completed orders - count should be 0
        expect(product_2_sp.units_sold_count).to eq(0)
        expect(product_2_sp.revenue).to eq(0)

        # Product 1 has 2 units sold (2 completed orders with quantity 1 each)
        expect(product_1_sp.units_sold_count).to eq(2)

        # Product 3 has 1 unit sold (1 completed order, pending orders not counted)
        expect(product_3_sp.units_sold_count).to eq(1)

        # Product 4 has no orders at all - count should be 0
        expect(product_4_sp.units_sold_count).to eq(0)
        expect(product_4_sp.revenue).to eq(0)

        # Product 2 & 4 have no completed sales, so they rank last in no fixed order
        expect(products.first(2).map(&:name)).to eq(['Product 1', 'Product 3'])
        expect(products.last(2).map(&:name)).to contain_exactly('Product 2', 'Product 4')
      end
    end
  end

  context 'options scopes' do
    let(:option_type) { Spree::OptionType.create!(name: 'option-type-1', label: 'Option Type 1') }
    let(:option_value) { Spree::OptionValue.create!(name: 'option-value-1', label: 'Option Value 1', option_type: option_type) }
    let!(:product) { create_product(name: 'Product 5', sku: 'PRODUCT-5', option_types: [option_type]) }
    let!(:variant) { create_variant(sku: 'SKU-1', product: product, option_values: [option_value]) }

    describe '.with_option_value' do
      subject(:with_option) { Spree::Product.method(:with_option_value) }

      it 'finds products by the option type, its name or its id', :aggregate_failures do
        expect(with_option.call(option_type.name, option_value.name).count).to eq({ product.id => 1 })
        expect(with_option.call(option_type, option_value.name).count).to eq({ product.id => 1 })
        expect(with_option.call(option_type.id, option_value.name).count).to eq({ product.id => 1 })
        expect(with_option.call(option_type, option_value.name).ids).to match_array([product.id])
      end

      it 'finds nothing by an unknown option type', :aggregate_failures do
        expect(with_option.call('fake', 'fake').count).to eq({})
        expect(with_option.call(0, 'fake').count).to eq({})
      end
    end
  end

  context 'channel-aware scopes' do
    let(:channel) { store.default_channel }
    let!(:active_product) { spree_products(:cap).tap { |product| product.update!(prices: [{ currency: 'USD', amount: 9.99 }], status: 'active') } }
    let(:draft_product)   { spree_products(:belt).tap { |product| product.update!(prices: [{ currency: 'USD', amount: 9.99 }], status: 'draft') } }
    let(:active_publication)  { active_product.product_publications.find_by(channel: channel) }

    context '.active(currency) under Spree::Current.channel' do
      let!(:pos_channel) { Spree::Channel.create!(store: store, code: 'pos', name: 'POS') }

      it 'returns status: active products with active publication on the current channel' do
        expect(Spree::Product.active('USD')).to include(active_product)
        expect(Spree::Product.active('USD')).not_to include(draft_product)
      end

      it 'excludes products whose publication on the current channel is unlisted in the past' do
        active_publication.update_columns(unpublished_at: 1.day.ago)
        expect(Spree::Product.active('USD')).not_to include(active_product)
      end

      it 'includes future-listed products under .active (legacy semantics — published_at filter requires explicit cutoff)' do
        active_publication.update_columns(published_at: 1.day.from_now)
        expect(Spree::Product.active('USD')).to include(active_product)
      end

      it 'excludes products that are listed on a different channel only' do
        active_publication.destroy
        Spree::ProductPublication.create!(product: active_product, channel: pos_channel)
        expect(Spree::Product.active('USD')).not_to include(active_product)
      end
    end

    context '.available(time, currency) cutoff' do
      it 'includes products whose publication is listed at or before the cutoff' do
        active_publication.update_columns(published_at: 2.days.ago)
        expect(Spree::Product.available(1.day.ago, 'USD')).to include(active_product)
      end

      it 'excludes products whose publication is listed after the cutoff' do
        active_publication.update_columns(published_at: Time.current)
        expect(Spree::Product.available(1.day.ago, 'USD')).not_to include(active_product)
      end
    end

    context '.available(..., include_preorderable: true)' do
      before { active_publication.update_columns(published_at: 1.day.from_now) }

      it 'excludes future-dated products by default' do
        expect(Spree::Product.available(Time.current, 'USD')).not_to include(active_product)
      end

      it 'includes a future-dated product with an active pre-order variant' do
        active_product.default_variant.update_columns(preorderable: true)
        expect(Spree::Product.available(Time.current, 'USD', include_preorderable: true)).to include(active_product)
      end

      it "excludes it when the pre-order's ship date has already passed" do
        active_product.default_variant.update_columns(preorderable: true, preorder_ships_at: 1.day.ago)
        expect(Spree::Product.available(Time.current, 'USD', include_preorderable: true)).not_to include(active_product)
      end

      it 'still excludes a future-dated product with no pre-order variant' do
        active_product.default_variant.update_columns(preorderable: false)
        expect(Spree::Product.available(Time.current, 'USD', include_preorderable: true)).not_to include(active_product)
      end
    end

    context '.not_discontinued under Spree::Current.channel' do
      it 'returns products whose current-channel publication is not unlisted' do
        expect(Spree::Product.not_discontinued).to include(active_product)
      end

      it 'excludes products whose publication is unlisted in the past' do
        active_publication.update_columns(unpublished_at: 1.day.ago)
        expect(Spree::Product.not_discontinued).not_to include(active_product)
      end

      it 'returns all when passed a falsey arg' do
        expect(Spree::Product.not_discontinued('0')).to include(active_product, draft_product)
      end
    end

    context 'legacy fallback when no channel context' do
      # Spree::Current.channel reads back through store.default_channel, so
      # stub directly to nil to exercise the column-based path.
      before { allow(Spree::Current).to receive(:channel).and_return(nil) }

      it 'falls back to the legacy Product.discontinue_on filter' do
        active_product.update_columns(discontinue_on: 1.day.ago)
        expect(Spree::Product.not_discontinued).not_to include(active_product)
      end
    end
  end
end
