require 'spec_helper'

RSpec.describe SpreeMeilisearch::ProductPresenter do
  use_record_fixtures

  let(:store) { @default_store }
  let(:product) { spree_products(:shirt).tap { |product| product.update!(name: 'Test Shirt') } }
  let(:presenter) { described_class.new(product, store) }

  describe '#call' do
    subject(:documents) { presenter.call }

    it 'returns an array of documents' do
      expect(documents).to be_an(Array)
      expect(documents).not_to be_empty
    end

    context 'document structure' do
      subject(:doc) { documents.first }

      it 'includes composite id and product_id' do
        expect(doc[:id]).to start_with(product.prefixed_id)
        expect(doc[:product_id]).to eq(product.prefixed_id)
      end

      it 'indexes an unrestricted product as available in every market' do
        expect(doc[:market_availability]).to eq('all')
        expect(doc[:market_ids]).to eq([])
      end

      it 'indexes the mode and the markets it names' do
        market = Spree::Market.create!(
          countries: [Spree::Country.by_iso('FR')],
          name: 'Market 1',
          currency: 'USD',
          default_locale: 'en',
          store: store
        )
        product.update!(market_availability: 'only', market_ids: [market.prefixed_id])

        expect(doc[:market_availability]).to eq('only')
        expect(doc[:market_ids]).to eq([market.id.to_s])
      end

      it 'includes locale and currency' do
        expect(doc[:locale]).to be_present
        expect(doc[:currency]).to be_present
      end

      it 'includes flat name and description' do
        expect(doc[:name]).to eq('Test Shirt')
        expect(doc[:slug]).to eq(product.slug)
      end

      it 'includes flat price' do
        expect(doc).to have_key(:price)
      end

      it 'includes stock status' do
        expect(doc).to have_key(:in_stock)
      end

      # As Spree::Product.in_stock reads it, so both providers agree.
      it 'is not in stock on a discontinued variant\'s stock' do
        variant = Spree::Variant.create!(sku: 'SKU-1', prices: [{ currency: 'USD', amount: 19.99 }], product: product)
        Spree::StockLevel.where(variant: Spree::Variant.where(product: product)).update_all(count_on_hand: 0, backorderable: false)
        variant.stock_levels.update_all(count_on_hand: 5)
        expect(described_class.new(product.reload, store).call.first[:in_stock]).to be(true)

        variant.update_column(:discontinue_on, 1.day.ago)
        expect(described_class.new(product.reload, store).call.first[:in_stock]).to be(false)
      end

      it 'includes timestamps' do
        expect(doc[:created_at]).to be_present
        expect(doc[:updated_at]).to be_present
      end

      it 'indexes the creation date as listing_date for a product published with no date' do
        expect(doc[:listing_date]).to eq(product.created_at.iso8601)
        expect(doc[:available_on]).to be_nil
      end

      it 'indexes the default channel publication date as listing_date when there is one' do
        published_at = 2.days.ago.change(usec: 0)
        product.product_publications.update_all(published_at: published_at)

        expect(described_class.new(product.reload, store).call.first[:listing_date]).to eq(published_at.iso8601)
      end

      # available_on decides whether search lists the product; the sort date must not change that.
      it 'keeps a product scheduled on the default channel listable from a channel where it is live' do
        other_channel = Spree::Channel.create!(store: store, code: 'pos', name: 'POS')
        Spree::ProductPublication.create!(product: product, channel: other_channel)
        scheduled_at = 1.day.from_now.change(usec: 0)
        product.product_publications.where(channel: store.default_channel).update_all(published_at: scheduled_at)
        Spree::Current.channel = other_channel

        document = described_class.new(product.reload, store).call.first

        expect(document[:available_on]).to be_nil
        expect(document[:listing_date]).to eq(scheduled_at.iso8601)
      end

      it 'includes category data as prefixed IDs' do
        expect(doc[:category_ids]).to be_an(Array)
      end

      it 'includes option data as prefixed IDs' do
        expect(doc[:option_type_ids]).to be_an(Array)
        expect(doc[:option_value_ids]).to be_an(Array)
      end

      it "names a seller's product by the seller's prefixed id" do
        seller = spree_sellers(:newcomer)
        product.update!(seller: seller)

        expect(doc[:seller_id]).to eq(seller.prefixed_id)
      end

      it "leaves the store's own product without a seller" do
        expect(doc).to include(seller_id: nil)
      end
    end

    context 'with custom fields' do
      let(:visible) do
        Spree::CustomFieldDefinition.create!(
          resource_type: 'Spree::Product',
          storefront_visible: true,
          field_type: 'Spree::CustomFields::ShortText',
          label: 'Title',
          searchable: true,
          namespace: 'custom',
          key: 'label'
        )
      end
      let(:hidden) do
        Spree::CustomFieldDefinition.create!(
          resource_type: 'Spree::Product',
          field_type: 'Spree::CustomFields::Number',
          label: 'Priority',
          storefront_visible: false,
          sortable: true,
          namespace: 'internal',
          key: 'margin'
        )
      end

      before do
        product.set_custom_field(visible, 'wool')
        product.set_custom_field(hidden, '40')
      end

      it 'indexes storefront-visible values and leaves admin-only ones out' do
        doc = documents.first

        expect(doc['cf_custom_label']).to eq('wool')
        expect(doc).not_to have_key('cf_internal_margin')
      end

      # Filters and sorting compare one value, whatever language a shopper browses in.
      it 'indexes the default-language value in the document of every language' do
        store.default_market.update!(supported_locales: 'de,en')
        product.custom_fields.find_by(custom_field_definition: visible).upsert_translations('de' => { 'value' => 'Wolle' })

        expect(presenter.call.to_h { |doc| [doc[:locale], doc['cf_custom_label']] }).to eq('de' => 'wool', 'en' => 'wool')
      end
    end

    context 'with categories' do
      let(:root_category) { Spree::Category.create!(store: store, name: 'Apparel') }
      let(:category) { Spree::Category.create!(name: 'Category 2', store: store, parent: root_category) }
      let(:product) { spree_products(:cap).tap { |product| product.update!(name: 'Test Shirt', categories: [category]) } }

      it 'indexes category_ids as prefixed IDs including ancestors' do
        doc = documents.first
        expect(doc[:category_ids]).to include(category.prefixed_id)
        expect(doc[:category_ids]).to include(root_category.prefixed_id)
        doc[:category_ids].each { |id| expect(id).to start_with('ctg_') }
      end
    end

    context 'with nested categories' do
      let(:root_category) { Spree::Category.create!(store: store, name: 'Apparel') }
      let(:parent) { Spree::Category.create!(store: store, parent: root_category, name: 'Men') }
      let(:child) { Spree::Category.create!(store: store, parent: parent, name: 'Jackets') }
      let(:product) do
        Spree::Product.create!(
          sku: 'PRODUCT-1',
          status: 'active',
          prices: [{ currency: 'USD', amount: 19.99 }],
          name: 'Test Jacket',
          channels: [store.default_channel],
          categories: [child]
        )
      end

      it 'indexes all ancestor category IDs so parent-level filtering works' do
        doc = documents.first
        expect(doc[:category_ids]).to include(child.prefixed_id)
        expect(doc[:category_ids]).to include(parent.prefixed_id)
        expect(doc[:category_ids]).to include(root_category.prefixed_id)
      end
    end

    context 'with collections' do
      let(:collection) { Spree::Collection.create!(name: 'Collection 1', store: store) }

      before { Spree::ProductCollection.create!(source: 'manual', collection: collection, product: product) }

      it 'indexes collection_ids as flat prefixed IDs (no ancestors)' do
        doc = documents.first
        expect(doc[:collection_ids]).to eq([collection.prefixed_id])
        expect(doc[:collection_ids].first).to start_with('coll_')
      end
    end

    context 'with catalogs' do
      it 'lists every catalog the product is in, active or not' do
        active = Spree::Catalog.create!(name: 'Wholesale Catalog 1', active: true, store: store)
        inactive = Spree::Catalog.create!(name: 'Wholesale Catalog 2', active: false, store: store)
        [active, inactive].each { |catalog| catalog.add_products([product.id]) }
        Spree::Catalog.create!(name: 'Wholesale Catalog 3', active: true, store: store)

        doc = described_class.new(product.reload, store).call.first

        expect(doc[:catalog_ids]).to match_array([active.prefixed_id, inactive.prefixed_id])
      end

      it 'lists none for a product in no catalog' do
        expect(presenter.call.first[:catalog_ids]).to eq([])
      end
    end

    context 'membership documents (manual sort)' do
      let(:collection) { Spree::Collection.create!(name: 'Collection 2', store: store) }

      before { Spree::ProductCollection.create!(source: 'manual', collection: collection, product: product, position: 4) }

      it 'emits a collection membership doc carrying position + full base payload' do
        member = documents.find { |d| d[:grouping_id] == collection.prefixed_id }

        expect(member).to be_present
        expect(member[:position]).to eq(4)
        expect(member[:name]).to eq('Test Shirt')            # full base payload copied
        expect(member[:product_id]).to eq(product.prefixed_id)
        expect(member[:id]).to include(collection.prefixed_id)
      end

      it 'leaves base docs without a grouping_id/position' do
        base = documents.reject { |d| d[:grouping_id] }

        expect(base).not_to be_empty
        base.each { |d| expect(d[:position]).to be_nil }
      end
    end

    context 'category membership positions (subtree-MIN)' do
      let(:parent) { Spree::Category.create!(store: store, name: 'Men') }
      let(:jackets) { Spree::Category.create!(store: store, parent: parent, name: 'Jackets') }
      let(:coats) { Spree::Category.create!(store: store, parent: parent, name: 'Coats') }
      let(:product) do
        Spree::Product.create!(
          sku: 'PRODUCT-2',
          status: 'active',
          prices: [{ currency: 'USD', amount: 19.99 }],
          name: 'Test Jacket',
          channels: [store.default_channel],
          categories: [jackets, coats]
        )
      end

      before do
        Spree::ProductCategory.where(product: product, category: jackets).update_all(position: 5)
        Spree::ProductCategory.where(product: product, category: coats).update_all(position: 2)
      end

      it 'emits a membership doc per ancestor-or-self, folding parent to the subtree minimum' do
        jackets_doc = documents.find { |d| d[:grouping_id] == jackets.prefixed_id }
        coats_doc = documents.find { |d| d[:grouping_id] == coats.prefixed_id }
        parent_doc = documents.find { |d| d[:grouping_id] == parent.prefixed_id }

        expect(jackets_doc[:position]).to eq(5)
        expect(coats_doc[:position]).to eq(2)
        expect(parent_doc[:position]).to eq(2) # MIN(5, 2) across the subtree
      end
    end

    context 'with multiple markets' do
      let!(:us_market) { store.default_market }
      let!(:eu_market) do
        Spree::Market.create!(
          countries: [Spree::Country.by_iso('DE')],
          store: store,
          name: 'EU',
          currency: 'EUR',
          default_locale: 'de',
          supported_locales: 'de,fr'
        )
      end

      # Product with prices in both currencies
      let(:product) do
        p = spree_products(:cap).tap { |product| product.update!(name: 'Test Shirt') }
        Spree::Price.create!(variant: p.default_variant, amount: 29.99, currency: 'EUR')
        p
      end

      # Reload store to pick up new markets
      let(:presenter) { described_class.new(product, store.reload) }

      it 'creates one document per market × locale where product has a price' do
        locales_currencies = documents.map { |d| [d[:locale], d[:currency]] }
        expect(locales_currencies).to include(['en', 'USD'])
        expect(locales_currencies).to include(['de', 'EUR'])
        expect(locales_currencies).to include(['fr', 'EUR'])
        expect(documents.size).to eq(3)
      end

      it 'each document has the correct currency and locale' do
        usd_doc = documents.find { |d| d[:currency] == 'USD' }
        eur_doc = documents.find { |d| d[:currency] == 'EUR' && d[:locale] == 'de' }

        expect(usd_doc[:locale]).to eq('en')
        expect(eur_doc[:locale]).to eq('de')
      end

      it 'each document has a unique composite id' do
        ids = documents.map { |d| d[:id] }
        expect(ids.uniq.size).to eq(ids.size)
      end

      it 'composite id includes product_id, locale, and currency' do
        doc = documents.first
        expect(doc[:id]).to match(/\A#{product.prefixed_id}_\w+_[A-Z]{3}\z/)
      end

      it 'includes the price for each currency' do
        usd_doc = documents.find { |d| d[:currency] == 'USD' }
        eur_doc = documents.find { |d| d[:currency] == 'EUR' }

        expect(usd_doc[:price]).to be_present
        expect(eur_doc[:price]).to eq(29.99)
      end

      it 'all documents share the same product_id' do
        product_ids = documents.map { |d| d[:product_id] }.uniq
        expect(product_ids).to eq([product.prefixed_id])
      end
    end

    context 'with market but product has no price in that currency' do
      let!(:us_market) { store.default_market }
      let!(:eu_market) do
        Spree::Market.create!(
          countries: [Spree::Country.by_iso('IT')],
          store: store,
          name: 'EU',
          currency: 'EUR',
          default_locale: 'de'
        )
      end

      # Product with USD price only — no EUR price
      let(:product) { spree_products(:cap).tap { |product| product.update!(name: 'USD Only Product') } }
      let(:presenter) { described_class.new(product, store.reload) }

      it 'skips markets where product has no price' do
        currencies = documents.map { |d| d[:currency] }
        expect(currencies).to include('USD')
        expect(currencies).not_to include('EUR')
      end

      it 'only creates documents for markets with matching prices' do
        expect(documents.size).to eq(1)
        expect(documents.first[:currency]).to eq('USD')
      end
    end

    context 'translation fallback' do
      let!(:us_market) do
        Spree::Market.create!(
          countries: [Spree::Country.by_iso('ES')],
          store: store,
          name: 'US',
          currency: 'USD',
          default_locale: 'en'
        )
      end
      let!(:eu_market) do
        Spree::Market.create!(
          countries: [Spree::Country.by_iso('NL')],
          store: store,
          name: 'EU',
          currency: 'EUR',
          default_locale: 'de'
        )
      end

      let(:product) do
        p = spree_products(:cap).tap { |product| product.update!(name: 'English Name') }
        Spree::Price.create!(variant: p.default_variant, amount: 19.99, currency: 'EUR')
        p
      end

      let(:presenter) { described_class.new(product, store.reload) }

      it 'falls back to default locale name when translation is missing' do
        de_doc = documents.find { |d| d[:locale] == 'de' }
        expect(de_doc[:name]).to eq('English Name')
      end
    end

    context "when the store's default locale is not the application's" do
      let(:dutch_store) { spree_stores(:other) }
      let(:product) { spree_products(:elsewhere).tap { |product| product.update!(name: 'Fiets') } }
      let(:presenter) { described_class.new(product, dutch_store.reload) }

      before do
        dutch_store.default_market.update!(default_locale: 'nl', supported_locales: 'nl,en')
        product.translations.create!(locale: 'en', name: 'Bicycle')
      end

      it 'indexes the base columns under the store locale and translations under theirs' do
        names = documents.reject { |d| d.key?(:grouping_id) }.to_h { |d| [d[:locale], d[:name]] }

        expect(names).to eq('nl' => 'Fiets', 'en' => 'Bicycle')
      end

      # A store cannot lose its last market, so the legacy branch is reached
      # here by hiding them.
      context 'and no market to build documents for' do
        let(:presenter) do
          described_class.new(product, dutch_store.reload.tap { |store| allow(store).to receive(:markets).and_return(Spree::Market.none) })
        end

        it "indexes one document in the store's locale, read from the base columns" do
          names = documents.reject { |d| d.key?(:grouping_id) }.map { |d| [d[:locale], d[:name]] }

          expect(names).to eq([%w[nl Fiets]])
        end
      end
    end

    context 'with option values' do
      let(:product) { spree_products(:mug) }

      it 'includes option value prefixed IDs' do
        doc = documents.first
        doc[:option_value_ids].each do |ov_id|
          expect(ov_id).to start_with('optval_')
        end
      end
    end

    # Mirrors Spree::Variant.for_option_filters, so both providers count the
    # same products for a value.
    context 'with variants a shopper cannot buy' do
      let(:grade) { Spree::OptionType.create!(name: 'grade', label: 'Grade', filterable: true) }
      let(:in_stock_value) { Spree::OptionValue.create!(option_type: grade, name: 'mint', label: 'Mint') }
      let(:sold_out_value) { Spree::OptionValue.create!(option_type: grade, name: 'good', label: 'Good') }
      let(:backorder_value) { Spree::OptionValue.create!(option_type: grade, name: 'played', label: 'Played') }
      let(:unpriced_value) { Spree::OptionValue.create!(option_type: grade, name: 'poor', label: 'Poor') }

      let!(:in_stock_variant) do
        Spree::Variant.create!(
          sku: 'SKU-2',
          prices: [{ currency: 'USD', amount: 19.99 }],
          product: product,
          option_values: [in_stock_value]
        )
      end
      let!(:sold_out_variant) do
        Spree::Variant.create!(
          sku: 'SKU-3',
          prices: [{ currency: 'USD', amount: 19.99 }],
          product: product,
          option_values: [sold_out_value]
        )
      end
      let!(:backorder_variant) do
        Spree::Variant.create!(
          sku: 'SKU-4',
          prices: [{ currency: 'USD', amount: 19.99 }],
          product: product,
          option_values: [backorder_value]
        )
      end
      let!(:unpriced_variant) { Spree::Variant.create!(sku: 'SKU-5', product: product, option_values: [unpriced_value]) }

      let(:doc) { described_class.new(product.reload, store).call.first }

      before do
        Spree::StockLevel.where(variant: product.variants).update_all(count_on_hand: 0, backorderable: false)
        Spree::StockLevel.where(variant: [in_stock_variant, unpriced_variant]).update_all(count_on_hand: 5)
        Spree::StockLevel.where(variant: backorder_variant).update_all(backorderable: true)
      end

      it 'indexes only the values of priced variants' do
        expect(doc[:option_value_ids]).to contain_exactly(in_stock_value.prefixed_id, sold_out_value.prefixed_id, backorder_value.prefixed_id)
      end

      it 'indexes the values the "in stock" filter keeps separately, counting backorders' do
        expect(doc[:in_stock_option_value_ids]).to contain_exactly(in_stock_value.prefixed_id, backorder_value.prefixed_id)
      end

      it 'indexes unpriced values when the store lists products without a price' do
        stub_store_preferences(show_products_without_price: true)

        expect(doc[:option_value_ids]).to include(unpriced_value.prefixed_id)
        expect(doc[:in_stock_option_value_ids]).to include(unpriced_value.prefixed_id)
      end

      it 'ignores checkout reservations, as the database search does' do
        Spree::StockLevel.where(variant: in_stock_variant).update_all(reserved_count: 5)

        expect(doc[:in_stock_option_value_ids]).to include(in_stock_value.prefixed_id)
      end

      it 'leaves out a discontinued variant' do
        sold_out_variant.update_column(:discontinue_on, 1.day.ago)

        expect(doc[:option_value_ids]).not_to include(sold_out_value.prefixed_id)
      end

      it 'marks a product with only backorderable stock as in stock' do
        Spree::StockLevel.where(variant: [in_stock_variant, unpriced_variant]).update_all(count_on_hand: 0)

        expect(doc[:in_stock]).to be true
      end
    end

    context 'with searchable / sortable custom_fields' do
      let!(:searchable_def) do
        Spree::CustomFieldDefinition.create!(
          resource_type: 'Spree::Product',
          storefront_visible: true,
          field_type: 'Spree::CustomFields::ShortText',
          searchable: true,
          namespace: 'custom',
          key: 'pinyin_name',
          label: 'Pinyin'
        )
      end
      let!(:sortable_def) do
        Spree::CustomFieldDefinition.create!(
          resource_type: 'Spree::Product',
          storefront_visible: true,
          field_type: 'Spree::CustomFields::Number',
          sortable: true,
          namespace: 'custom',
          key: 'priority',
          label: 'Priority'
        )
      end
      let!(:ignored_def) do
        Spree::CustomFieldDefinition.create!(
          resource_type: 'Spree::Product',
          storefront_visible: true,
          field_type: 'Spree::CustomFields::ShortText',
          namespace: 'custom',
          key: 'internal_note',
          label: 'Note'
        )
      end

      before do
        product.set_custom_field(searchable_def, 'mao-tai')
        product.set_custom_field(sortable_def, '10')
        product.set_custom_field(ignored_def, 'secret')
      end

      it 'indexes searchable and sortable custom_field values as cf_* attributes' do
        doc = documents.first
        expect(doc['cf_custom_pinyin_name']).to eq('mao-tai')
        expect(doc['cf_custom_priority']).to eq(10.0)
        expect(doc).not_to have_key('cf_custom_internal_note')
      end

      it 'indexes dates as ISO 8601 strings and several choices as a list' do
        launch = Spree::CustomFieldDefinition.create!(
          resource_type: 'Spree::Product',
          storefront_visible: true,
          field_type: 'Spree::CustomFields::Date',
          label: 'Delivery date',
          sortable: true,
          namespace: 'custom',
          key: 'launch'
        )
        zones = Spree::CustomFieldDefinition.create!(
          resource_type: 'Spree::Product',
          storefront_visible: true,
          field_type: 'Spree::CustomFields::Choice',
          label: 'Zone',
          validations: { choices: [{ value: 'a', label: 'Zone A' }, { value: 'b', label: 'Zone B' }, { value: 'c', label: 'Zone C' }],
                         multiple: true },
          searchable: true,
          namespace: 'custom',
          key: 'zones'
        )
        product.set_custom_field(launch, '2026-10-12')
        product.set_custom_field(zones, %w[a c])

        doc = described_class.new(product.reload, store).call.first
        expect(doc['cf_custom_launch']).to eq('2026-10-12')
        expect(doc['cf_custom_zones']).to eq(%w[a c])
      end

      it 'uses the same cf_* attributes on every market/locale document' do
        Spree::Market.create!(
          countries: [Spree::Country.by_iso('SE')],
          store: store,
          name: 'US',
          currency: 'USD',
          default_locale: 'en'
        )
        Spree::Market.create!(
          countries: [Spree::Country.by_iso('DE')],
          store: store,
          name: 'EU',
          currency: 'EUR',
          default_locale: 'de'
        )
        Spree::Price.create!(variant: product.default_variant, amount: 9.99, currency: 'EUR')

        docs = described_class.new(product.reload, store.reload).call
        expect(docs.size).to be > 1

        cf_keys = docs.first.keys.grep(/\Acf_/)
        docs.each do |doc|
          expect(doc.slice(*cf_keys)).to eq(docs.first.slice(*cf_keys))
        end
      end

      it 'casts number custom_field values to Float' do
        decimal_def = Spree::CustomFieldDefinition.create!(
          resource_type: 'Spree::Product',
          storefront_visible: true,
          field_type: 'Spree::CustomFields::Number',
          sortable: true,
          namespace: 'custom',
          key: 'rating',
          label: 'Rating'
        )
        product.set_custom_field(decimal_def, '42.5')

        doc = described_class.new(product.reload, store).call.first
        expect(doc['cf_custom_rating']).to eq(42.5)
      end

      it 'omits registered keys when the product has no value' do
        Spree::CustomFieldDefinition.create!(
          resource_type: 'Spree::Product',
          storefront_visible: true,
          field_type: 'Spree::CustomFields::ShortText',
          searchable: true,
          namespace: 'custom',
          key: 'origin',
          label: 'Origin'
        )

        doc = described_class.new(product.reload, store).call.first
        expect(doc).not_to have_key('cf_custom_origin')
      end

      it 'includes no cf_* attributes when no definitions are searchable or sortable' do
        Spree::CustomFieldDefinition.destroy_all

        doc = described_class.new(product.reload, store).call.first
        expect(doc.keys.grep(/\Acf_/)).to be_empty
      end
    end
  end
end
