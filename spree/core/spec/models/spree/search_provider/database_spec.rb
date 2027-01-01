require 'spec_helper'

module Spree
  RSpec.describe SearchProvider::Database do
    use_record_fixtures

    let(:store) { @default_store }
    let(:provider) { described_class.new(store) }

    let!(:product_1) { spree_products(:shirt).tap { |product| product.update!(name: 'Blue Shirt', prices: [{ currency: 'USD', amount: 30 }]) } }
    let!(:product_2) { spree_products(:cap).tap { |product| product.update!(name: 'Red Pants', prices: [{ currency: 'USD', amount: 10 }]) } }
    let!(:product_3) { spree_products(:belt).tap { |product| product.update!(name: 'Blue Jacket', prices: [{ currency: 'USD', amount: 20 }]) } }

    describe '#search_and_filter' do
      let(:scope) { store.products.where(id: [product_1, product_2, product_3]) }

      context 'with text search' do
        subject(:result) { provider.search_and_filter(scope: scope, query: 'blue') }

        it 'returns the matching products and their count, without filter facets', :aggregate_failures do
          expect(result).to be_a(SearchProvider::SearchResult)
          expect(result).not_to respond_to(:filters)

          expect(result.products).to include(product_1, product_3)
          expect(result.products).not_to include(product_2)
          expect(result.total_count).to eq(2)
        end
      end

      context 'without search query' do
        subject(:result) { provider.search_and_filter(scope: scope) }

        it 'returns all products' do
          expect(result.products).to include(product_1, product_2, product_3)
        end

        it 'returns correct total count' do
          expect(result.total_count).to eq(3)
        end
      end

      context 'with blank query' do
        subject(:result) { provider.search_and_filter(scope: scope, query: '') }

        it 'returns all products' do
          expect(result.total_count).to eq(3)
        end
      end

      context 'with pagination' do
        subject(:result) { provider.search_and_filter(scope: scope, page: 1, limit: 2) }

        it 'limits results' do
          expect(result.products.length).to eq(2)
        end

        it 'returns full total count' do
          expect(result.total_count).to eq(3)
        end
      end

      context 'with page 2' do
        subject(:result) { provider.search_and_filter(scope: scope, page: 2, limit: 2) }

        it 'offsets results' do
          expect(result.products.length).to eq(1)
        end
      end

      # PostgreSQL moves a row when it is written, so without a last sort key a
      # product saved between two requests turns up on both pages.
      context 'when a product is saved between two pages' do
        def ids_across_pages(sort)
          first = provider.search_and_filter(scope: scope, sort: sort, page: 1, limit: 2).products.map(&:id)
          product_1.update_columns(updated_at: 1.minute.from_now)
          first + provider.search_and_filter(scope: scope, sort: sort, page: 2, limit: 2).products.map(&:id)
        end

        let(:in_order) { [product_1, product_2, product_3].map(&:id).sort }

        before { Spree::Price.where(variant_id: [product_1, product_2, product_3].map(&:default_variant_id)).update_all(amount: 10) }

        it 'lists each product once with no sort' do
          expect(ids_across_pages(nil)).to eq(in_order)
        end

        it 'lists each product once when they tie on the sort' do
          expect(ids_across_pages('price')).to eq(in_order)
        end
      end

      context 'with sorting' do
        subject(:result) { provider.search_and_filter(scope: scope, sort: 'name') }

        it 'sorts by name ascending' do
          names = result.products.map(&:name)
          expect(names).to eq(names.sort)
        end
      end

      context 'with descending sort' do
        subject(:result) { provider.search_and_filter(scope: scope, sort: '-name') }

        it 'sorts by name descending' do
          names = result.products.map(&:name)
          expect(names).to eq(names.sort.reverse)
        end
      end

      context 'with a name sort in a non-default locale' do
        let(:category) { Spree::Category.create!(name: 'Clothing') }

        before do
          product_2.translations.create!(locale: 'de', name: 'Anzug')
          [product_1, product_2, product_3].each { |product| product.categories << category }
        end

        it 'sorts filtered products by the translation, falling back to the base name' do
          products = Mobility.with_locale(:de) do
            provider.search_and_filter(scope: scope, filters: { 'in_category' => category.prefixed_id }, sort: 'name').products.to_a
          end

          expect(products).to eq([product_2, product_3, product_1])
        end
      end

      context 'with an available_on sort' do
        let(:oldest_first) { provider.search_and_filter(scope: scope, sort: 'available_on').products.to_a }
        let(:newest_first) { provider.search_and_filter(scope: scope, sort: '-available_on').products.to_a }

        before do
          product_1.update_columns(created_at: 3.days.ago)
          product_2.update_columns(created_at: 1.day.ago)
          product_3.update_columns(created_at: 2.days.ago)
        end

        it 'orders products published with no date by when they were created' do
          expect(oldest_first).to eq([product_1, product_3, product_2])
          expect(newest_first).to eq([product_2, product_3, product_1])
        end

        it "prefers the product's publication date on the current channel, then its legacy available_on" do
          product_2.product_publications.update_all(published_at: 5.days.ago)
          product_1.update_columns(available_on: 4.days.ago)

          expect(oldest_first).to eq([product_2, product_1, product_3])
          expect(newest_first).to eq([product_3, product_1, product_2])
        end

        it 'breaks ties so the two directions are exact opposites' do
          created_at = 1.day.ago
          [product_1, product_2, product_3].each { |product| product.update_columns(created_at: created_at) }

          expect(oldest_first).to eq([product_1, product_2, product_3])
          expect(newest_first).to eq(oldest_first.reverse)
        end

        it 'sorts a filtered, distinct scope' do
          category = Spree::Category.create!(name: 'Category 2')
          [product_1, product_2, product_3].each { |product| product.categories << category }

          products = provider.search_and_filter(scope: scope, filters: { 'in_category' => category.prefixed_id }, sort: '-available_on').products.to_a
          expect(products).to eq([product_2, product_3, product_1])
        end
      end

      # PostgreSQL refuses a distinct list ordered by a column it does not select.
      it 'sorts a filtered list by a joined column without DISTINCT' do
        product_1.default_variant.update!(sku: 'B')
        product_2.default_variant.update!(sku: 'C')
        product_3.default_variant.update!(sku: 'A')

        products = described_class.new(store, audience: nil).
                   search_and_filter(scope: scope, filters: { 'price_gte' => 5 }, sort: 'default_variant_sku').products

        expect(products.to_a).to eq([product_3, product_1, product_2])
        expect(products.distinct_value).to be_falsey
      end

      it 'lists a product once when sorted by a column with many values per product' do
        2.times { create_variant(product: product_1) }

        %w[variants_sku variants_unknown default_variant_product_variants_sku].each do |sort|
          products = described_class.new(store, audience: nil).
                     search_and_filter(scope: scope, filters: { 'price_gte' => 0 }, sort: sort).products

          expect(products.to_a).to contain_exactly(product_1, product_2, product_3)
        end
      end

      it 'applies only the first sorts of a very long list' do
        allow(Spree::Product).to receive(:ransack).and_call_original
        sort = ['name', *Array.new(50) { |index| "unknown_#{index}" }].join(',')

        products = described_class.new(store, audience: nil).
                   search_and_filter(scope: scope, filters: { 'price_gte' => 0 }, sort: sort).products

        expect(products.map(&:name)).to eq(products.map(&:name).sort)
        expect(Spree::Product).to have_received(:ransack).at_most(15).times
      end

      it 'keeps a sort a store adds as a scope or an alias' do
        product_1.update!(name: 'B')
        product_2.update!(name: 'C')
        product_3.update!(name: 'A')
        %i[sort_by_popularity_desc sort_by_seller_rating_desc].each do |name|
          allow(Spree::Product).to receive(name) { Spree::Product.order(name: :desc) }
        end
        allow(Spree::Product).to receive(:_ransack_aliases).and_return('title' => 'name')

        sorted = %w[-popularity -seller_rating -title].map do |sort|
          described_class.new(store, audience: nil).
            search_and_filter(scope: scope, filters: { 'price_gte' => 0 }, sort: sort).products.to_a
        end

        expect(sorted).to all(eq([product_2, product_1, product_3]))
      end

      it 'lists a product once when filtered by any SKU and sorted by the default one' do
        product_1.default_variant.update!(sku: 'B')
        create_variant(product: product_1).update!(sku: 'A')
        create_variant(product: product_1).update!(sku: 'Z')
        product_2.default_variant.update!(sku: 'C')
        product_3.default_variant.update!(sku: 'AA')

        products = described_class.new(store, audience: nil).
                   search_and_filter(scope: scope, filters: { 'variants_sku_present' => '1' }, sort: 'default_variant_sku').products

        expect(products.to_a).to eq([product_3, product_1, product_2])
      end

      context 'with custom price sort' do
        subject(:result) { provider.search_and_filter(scope: scope, sort: 'price') }

        it 'sorts by price ascending' do
          expect(result.products.to_a).to eq([product_2, product_3, product_1])
        end
      end

      context 'with ransack filters' do
        subject(:result) { provider.search_and_filter(scope: scope, filters: { 'name_cont' => 'Shirt' }) }

        it 'filters by ransack params' do
          expect(result.products).to include(product_1)
          expect(result.products).not_to include(product_2, product_3)
        end
      end

      # Both price sorts are ransackable scopes, so a caller can send one as a
      # filter. They add `spree_products.*` to the select list, which the
      # count used to choke on.
      context 'with a price sort sent as a filter' do
        it 'counts and sorts by price ascending', :aggregate_failures do
          result = provider.search_and_filter(scope: scope, filters: { 'ascend_by_price' => '1' })

          expect(result.total_count).to eq(3)
          expect(result.products.to_a).to eq([product_2, product_3, product_1])
        end

        it 'counts and sorts by price descending', :aggregate_failures do
          result = provider.search_and_filter(scope: scope, filters: { 'descend_by_price' => '1' })

          expect(result.total_count).to eq(3)
          expect(result.products.to_a).to eq([product_1, product_3, product_2])
        end

        it 'keeps an explicit sort over the filter' do
          result = provider.search_and_filter(scope: scope, sort: '-price', filters: { 'ascend_by_price' => '1' })

          expect(result.products.to_a).to eq([product_1, product_3, product_2])
        end

        it 'does not sort when the flag is off' do
          result = provider.search_and_filter(scope: scope, filters: { 'ascend_by_price' => '0' })

          expect(result.products.to_a).to eq([product_1, product_2, product_3].sort_by(&:id))
        end

        it 'does not sort when the flag is sent as a list' do
          result = provider.search_and_filter(scope: scope, filters: { 'ascend_by_price' => ['false'] })

          expect(result.total_count).to eq(3)
          expect(result.products.to_a).to eq([product_1, product_2, product_3].sort_by(&:id))
        end

        it 'gives no sort to a shopper who may not see prices' do
          allow(Spree::Current).to receive(:prices_hidden).and_return(true)

          expect(provider.filter_sort('ascend_by_price' => '1')).to be_nil
          expect(described_class.new(store, audience: nil).filter_sort('ascend_by_price' => '1')).to eq('price')
        end

        it 'counts the filters for a listing that sorts by price' do
          expect(provider.filters(scope: scope, filters: { 'ascend_by_price' => '1' }).total_count).to eq(3)
        end
      end

      context 'with search and filters combined' do
        subject(:result) { provider.search_and_filter(scope: scope, query: 'blue', filters: { 'name_cont' => 'Shirt' }) }

        it 'applies both search and filters' do
          expect(result.products).to include(product_1)
          expect(result.products).not_to include(product_2, product_3)
        end
      end

      context 'with in_category filter' do
        let(:parent_category) { Spree::Category.create!(name: 'Clothing') }
        let(:child_category) { Spree::Category.create!(parent: parent_category, name: 'Shirts') }

        before do
          product_1.categories << child_category
          product_2.categories << parent_category
        end

        it 'returns products directly in the category' do
          result = provider.search_and_filter(scope: scope, filters: { 'in_category' => child_category.prefixed_id })
          expect(result.products).to include(product_1)
          expect(result.products).not_to include(product_2, product_3)
        end

        it 'returns products in descendant categories when filtering by parent' do
          result = provider.search_and_filter(scope: scope, filters: { 'in_category' => parent_category.prefixed_id })
          expect(result.products).to include(product_1, product_2)
          expect(result.products).not_to include(product_3)
        end

        it 'returns no products for an invalid category ID' do
          result = provider.search_and_filter(scope: scope, filters: { 'in_category' => 'ctg_nonexistent' })
          expect(result.products).to be_empty
          expect(result.total_count).to eq(0)
        end
      end

      context 'with in_categories filter (multiple, OR logic)' do
        let(:shirts_taxon) { Spree::Category.create!(name: 'Shirts') }
        let(:pants_taxon) { Spree::Category.create!(name: 'Pants') }

        before do
          product_1.categories << shirts_taxon
          product_2.categories << pants_taxon
        end

        it 'returns products in any of the given categories' do
          result = provider.search_and_filter(scope: scope, filters: { 'in_categories' => [shirts_taxon.prefixed_id, pants_taxon.prefixed_id] })
          expect(result.products).to include(product_1, product_2)
          expect(result.products).not_to include(product_3)
        end
      end

      context 'with_option_value_ids disjunctive filtering' do
        let(:color) { Spree::OptionType.create!(name: 'color', label: 'Color', filterable: true) }
        let(:size) { Spree::OptionType.create!(name: 'size', label: 'Size', filterable: true) }
        let(:blue) { Spree::OptionValue.create!(option_type: color, name: 'blue', label: 'Blue') }
        let(:red) { Spree::OptionValue.create!(option_type: color, name: 'red', label: 'Red') }
        let(:small) { Spree::OptionValue.create!(option_type: size, name: 's', label: 'S') }
        let(:large) { Spree::OptionValue.create!(option_type: size, name: 'l', label: 'L') }

        before do
          create_variant(sku: 'SKU-1', product: product_1, option_values: [blue, small]) # product_1: Blue + S
          create_variant(sku: 'SKU-2', product: product_2, option_values: [red, small]) # product_2: Red + S
          create_variant(sku: 'SKU-3', product: product_3, option_values: [blue, large]) # product_3: Blue + L
        end

        it 'ORs within same option type: Blue OR Red returns all 3 products' do
          result = provider.search_and_filter(scope: scope, filters: { 'with_option_value_ids' => [blue.prefixed_id, red.prefixed_id] })
          expect(result.products).to include(product_1, product_2, product_3)
        end

        it 'ANDs across option types: Blue AND S returns only products with both' do
          result = provider.search_and_filter(scope: scope, filters: { 'with_option_value_ids' => [blue.prefixed_id, small.prefixed_id] })
          expect(result.products).to include(product_1)
          expect(result.products).not_to include(product_2, product_3)
        end

        it 'ANDs across option types: (Blue OR Red) AND S' do
          result = provider.search_and_filter(scope: scope, filters: { 'with_option_value_ids' => [blue.prefixed_id, red.prefixed_id, small.prefixed_id] })
          expect(result.products).to include(product_1, product_2)
          expect(result.products).not_to include(product_3)
        end

        # A product is listed when some variant is priced and some variant is in
        # stock, but the value the shopper picked must be on one that is.
        context 'when the only variant carrying a value has no price' do
          let(:filters) { { 'with_option_value_ids' => [red.prefixed_id] } }

          before { product_2.variants.detect { |variant| variant.option_values.include?(red) }.prices.delete_all }

          it 'does not list the product' do
            expect(provider.search_and_filter(scope: scope, filters: filters).products).not_to include(product_2)
          end

          it 'still lists it in the back office' do
            back_office = described_class.new(store, audience: nil)

            expect(back_office.search_and_filter(scope: scope, filters: filters).products).to include(product_2)
          end
        end

        context 'when the shopper asks for stock' do
          let(:filters) { { 'with_option_value_ids' => [blue.prefixed_id], 'in_stock' => '1' } }
          # product_1 stays in stock through this red variant; its blue one is sold out.
          let!(:product_1_red) { create_variant(sku: 'SKU-4', product: product_1, option_values: [red, large]) }

          before do
            Spree::StockLevel.update_all(count_on_hand: 0, backorderable: false)
            Spree::StockLevel.where(variant: product_1_red).update_all(count_on_hand: 5)
            Spree::StockLevel.where(variant: product_3.variants).update_all(count_on_hand: 5)
          end

          it 'lists only products whose matching variant is itself in stock' do
            result = provider.search_and_filter(scope: scope, filters: filters)

            expect(result.products).to include(product_3)
            expect(result.products).not_to include(product_1)
          end
        end
      end

      context "with 'manual' sort by category" do
        let(:parent_category) { Spree::Category.create!(name: 'Clothing') }
        let(:child_category) { Spree::Category.create!(parent: parent_category, name: 'Shirts') }

        before do
          # Positions deliberately differ from id/creation order so the assertion
          # proves position ordering (not incidental default order). Positions span
          # the parent AND its descendant — manual sort collapses the subtree by MIN.
          #
          # Written with update_column: a position given on create makes
          # acts_as_list renumber siblings on each insert and overwrite the
          # explicit values below.
          Spree::ProductCategory.create!(category: parent_category, product: product_2).update_column(:position, 1)
          Spree::ProductCategory.create!(category: child_category,  product: product_1).update_column(:position, 2)
          Spree::ProductCategory.create!(category: parent_category, product: product_3).update_column(:position, 3)
        end

        it 'orders products by their manual position within the category and its descendants' do
          result = provider.search_and_filter(scope: scope, filters: { 'in_category' => parent_category.prefixed_id }, sort: 'manual')
          expect(result.products.to_a).to eq([product_2, product_1, product_3])
        end
      end

      context "with 'manual' sort by collection" do
        let(:collection) { Spree::Collection.create!(name: 'Collection 1', store: store) }

        before do
          Spree::ProductCollection.create!(collection: collection, product: product_3, source: 'manual').update_column(:position, 1)
          Spree::ProductCollection.create!(collection: collection, product: product_1, source: 'manual').update_column(:position, 2)
          Spree::ProductCollection.create!(collection: collection, product: product_2, source: 'manual').update_column(:position, 3)
        end

        it 'orders products by their manual position within the collection' do
          result = provider.search_and_filter(scope: scope, filters: { 'in_collection' => collection.prefixed_id }, sort: 'manual')
          expect(result.products.to_a).to eq([product_3, product_1, product_2])
        end
      end

      context 'with no sort param on a category page' do
        let(:category) { Spree::Category.create!(name: 'Clothing') }

        before do
          Spree::ProductCategory.create!(category: category, product: product_2).update_column(:position, 1)
          Spree::ProductCategory.create!(category: category, product: product_1).update_column(:position, 2)
        end

        it 'defaults to the merchant manual (position) order' do
          result = provider.search_and_filter(scope: scope, filters: { 'in_category' => category.prefixed_id })
          expect(result.products.to_a).to eq([product_2, product_1])
        end
      end

      context "with 'manual' sort and no category/collection filter" do
        subject(:result) { provider.search_and_filter(scope: scope, sort: 'manual') }

        it 'falls back to the default order without raising' do
          expect { result.products.to_a }.not_to raise_error
          expect(result.products).to include(product_1, product_2, product_3)
          expect(result.total_count).to eq(3)
        end
      end

      context 'with searchable custom_fields' do
        let!(:definition) { create_custom_field_definition(label: 'Title', searchable: true, key: 'label') }

        before do
          product_2.set_custom_field(definition, 'wool-blend')
        end

        it 'finds products by searchable custom_field value' do
          result = provider.search_and_filter(scope: scope, query: 'wool')
          expect(result.products).to include(product_2)
          expect(result.products).not_to include(product_1, product_3)
        end
      end

      # The storefront never shows an admin-only value, so a shopper must not
      # be able to read it back through search, a sort or a range filter.
      context 'with admin-only custom_fields' do
        let!(:definition) do
          create_custom_field_definition(
            field_type: 'Spree::CustomFields::Number',
            label: 'Priority',
            storefront_visible: false,
            sortable: true,
            namespace: 'internal',
            key: 'margin'
          )
        end
        # Text, so the search probe cannot collide with a generated SKU the
        # way a short number can.
        let!(:note) do
          create_custom_field_definition(
            label: 'Title',
            storefront_visible: false,
            searchable: true,
            namespace: 'internal',
            key: 'note'
          )
        end

        before do
          product_1.set_custom_field(definition, '40')
          product_2.set_custom_field(definition, '12')
          product_1.set_custom_field(note, 'zq-hidden-note')
        end

        it 'ignores them for shoppers' do
          expect(provider.search_and_filter(scope: scope, query: 'zq-hidden-note').products).to be_empty
          expect(provider.search_and_filter(scope: scope, filters: { 'cf_internal_margin_gteq' => '30' }).products).to match_array([product_1, product_2, product_3])
          expect(provider.search_and_filter(scope: scope, sort: '-cf_internal_margin').products.to_a).
            to eq(provider.search_and_filter(scope: scope).products.to_a)
          expect(provider.filters(scope: scope).sort_options.map { |option| option[:id] }).not_to include('cf_internal_margin')
        end

        it 'keeps them for the back office' do
          back_office = described_class.new(store, audience: nil)

          expect(back_office.search_and_filter(scope: scope, filters: { 'cf_internal_margin_gteq' => '30' }).products).to eq([product_1])
        end
      end

      context 'with sortable custom_fields' do
        let!(:definition) { create_custom_field_definition(label: 'Title', sortable: true, key: 'label') }

        before do
          product_1.set_custom_field(definition, 'charlie')
          product_2.set_custom_field(definition, 'alpha')
          product_3.set_custom_field(definition, 'bravo')
        end

        it 'sorts ascending by cf_* attribute' do
          result = provider.search_and_filter(scope: scope, sort: 'cf_custom_label')
          expect(result.products.map(&:id)).to eq([product_2.id, product_3.id, product_1.id])
        end

        it 'sorts descending by -cf_* attribute' do
          result = provider.search_and_filter(scope: scope, sort: '-cf_custom_label')
          expect(result.products.map(&:id)).to eq([product_1.id, product_3.id, product_2.id])
        end

        it 'sorts with Ransack filters present (SELECT DISTINCT compatible)' do
          result = provider.search_and_filter(
            scope: scope,
            filters: { 'name_cont' => 'Blue' },
            sort: 'cf_custom_label'
          )
          expect(result.products.map(&:id)).to eq([product_3.id, product_1.id])
        end

        context 'with missing custom_field values' do
          before do
            product_2.custom_fields.destroy_all
          end

          it 'keeps missing values last when sorting ascending' do
            result = provider.search_and_filter(scope: scope, sort: 'cf_custom_label')
            expect(result.products.map(&:id)).to eq([product_3.id, product_1.id, product_2.id])
          end

          it 'keeps missing values last when sorting descending' do
            result = provider.search_and_filter(scope: scope, sort: '-cf_custom_label')
            expect(result.products.map(&:id)).to eq([product_1.id, product_3.id, product_2.id])
          end
        end
      end

      context 'with custom_field filters' do
        let!(:material) { create_custom_field_definition(label: 'Title', searchable: true, key: 'material') }
        let!(:weight) do
          create_custom_field_definition(
            field_type: 'Spree::CustomFields::Number',
            label: 'Priority',
            sortable: true,
            key: 'weight'
          )
        end

        before do
          product_1.set_custom_field(material, 'wool-blend')
          product_2.set_custom_field(material, 'cotton')
          product_1.set_custom_field(weight, '10')
          product_2.set_custom_field(weight, '2')
          product_3.set_custom_field(weight, '3.5')
        end

        it 'filters text values with cont' do
          result = provider.search_and_filter(scope: scope, filters: { 'cf_custom_material_cont' => 'wool' })
          expect(result.products).to contain_exactly(product_1)
          expect(result.total_count).to eq(1)
        end

        it 'filters text values case-insensitively with i_cont' do
          result = provider.search_and_filter(scope: scope, filters: { 'cf_custom_material_i_cont' => 'WOOL' })
          expect(result.products).to contain_exactly(product_1)
        end

        it 'filters text values with eq' do
          result = provider.search_and_filter(scope: scope, filters: { 'cf_custom_material_eq' => 'cotton' })
          expect(result.products).to contain_exactly(product_2)
        end

        it 'filters text values with not_eq (value set and different)' do
          result = provider.search_and_filter(scope: scope, filters: { 'cf_custom_material_not_eq' => 'cotton' })
          expect(result.products).to contain_exactly(product_1)
        end

        it 'filters text values with start and end' do
          result = provider.search_and_filter(scope: scope, filters: { 'cf_custom_material_start' => 'wool' })
          expect(result.products).to contain_exactly(product_1)

          result = provider.search_and_filter(scope: scope, filters: { 'cf_custom_material_end' => 'blend' })
          expect(result.products).to contain_exactly(product_1)
        end

        it 'filters numerically rather than lexicographically' do
          result = provider.search_and_filter(scope: scope, filters: { 'cf_custom_weight_gteq' => '3' })
          expect(result.products).to contain_exactly(product_1, product_3)

          result = provider.search_and_filter(scope: scope, filters: { 'cf_custom_weight_lt' => '3' })
          expect(result.products).to contain_exactly(product_2)
        end

        it 'filters with present and blank' do
          result = provider.search_and_filter(scope: scope, filters: { 'cf_custom_material_present' => '1' })
          expect(result.products).to contain_exactly(product_1, product_2)

          result = provider.search_and_filter(scope: scope, filters: { 'cf_custom_material_blank' => '1' })
          expect(result.products).to contain_exactly(product_3)
        end

        it 'combines custom_field and ransack filters' do
          result = provider.search_and_filter(
            scope: scope,
            filters: { 'name_cont' => 'Blue', 'cf_custom_weight_gteq' => '5' }
          )
          expect(result.products).to contain_exactly(product_1)
        end

        it 'combines custom_field filters with custom_field sort' do
          result = provider.search_and_filter(
            scope: scope,
            filters: { 'cf_custom_weight_gteq' => '3' },
            sort: '-cf_custom_weight'
          )
          expect(result.products.map(&:id)).to eq([product_1.id, product_3.id])
        end

        it 'ignores non-numeric values on number predicates' do
          result = provider.search_and_filter(scope: scope, filters: { 'cf_custom_weight_gteq' => 'abc' })
          expect(result.total_count).to eq(3)
        end

        it 'ignores cf_ keys that match no definition' do
          result = provider.search_and_filter(scope: scope, filters: { 'cf_bogus_field_eq' => 'x' })
          expect(result.total_count).to eq(3)
        end
      end

      context "with 'manual' sort and a non-grouping filter" do
        subject(:result) { provider.search_and_filter(scope: scope, sort: 'manual', filters: { 'name_cont' => 'Blue' }) }

        it 'applies the filter and falls back to the default order' do
          expect(result.products).to include(product_1, product_3)
          expect(result.products).not_to include(product_2)
          expect(result.total_count).to eq(2)
        end
      end

      context 'with sortable number custom_fields' do
        let!(:definition) do
          create_custom_field_definition(
            field_type: 'Spree::CustomFields::Number',
            label: 'Priority',
            sortable: true,
            key: 'weight'
          )
        end

        before do
          product_1.set_custom_field(definition, '10')
          product_2.set_custom_field(definition, '2')
          product_3.set_custom_field(definition, '3')
        end

        it 'sorts ascending numerically rather than lexicographically' do
          result = provider.search_and_filter(scope: scope, sort: 'cf_custom_weight')
          expect(result.products.map(&:id)).to eq([product_2.id, product_3.id, product_1.id])
        end

        it 'sorts descending numerically' do
          result = provider.search_and_filter(scope: scope, sort: '-cf_custom_weight')
          expect(result.products.map(&:id)).to eq([product_1.id, product_3.id, product_2.id])
        end
      end
    end

    describe '#filters' do
      let(:scope) { store.products.where(id: [product_1, product_2, product_3]) }

      subject(:result) { provider.filters(scope: scope) }

      it 'returns a FiltersResult' do
        expect(result).to be_a(SearchProvider::FiltersResult)
      end

      it 'returns sort options as objects' do
        expect(result.sort_options).to be_an(Array)
        ids = result.sort_options.map { |o| o[:id] }
        expect(ids).to include('price', '-price', 'best_selling')
      end

      context 'with sortable custom_field definitions' do
        let!(:definition) { create_custom_field_definition(sortable: true, key: 'label', label: 'Material') }

        it 'includes custom_field sort options' do
          ids = result.sort_options.map { |o| o[:id] }
          expect(ids).to include('cf_custom_label', '-cf_custom_label')
        end

        it 'includes human-readable labels for custom_field sort options' do
          by_id = result.sort_options.index_by { |o| o[:id] }
          expect(by_id['cf_custom_label'][:label]).to eq("Material (#{I18n.t('spree.sort_a_to_z')})")
          expect(by_id['-cf_custom_label'][:label]).to eq("Material (#{I18n.t('spree.sort_z_to_a')})")
        end
      end

      it 'returns total count' do
        expect(result.total_count).to eq(3)
      end

      context 'with text search' do
        subject(:result) { provider.filters(scope: scope, query: 'blue') }

        it 'returns filtered total count' do
          expect(result.total_count).to eq(2)
        end
      end
    end
  end
end
