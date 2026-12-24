require 'spec_helper'

RSpec.describe Spree::Exports::Products, type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:export) { described_class.new(store: store) }

  describe '#scope' do
    let!(:archived_product) { spree_products(:shirt).tap { |product| product.update!(status: 'archived') } }
    let!(:test_product) { spree_products(:cap).tap { |product| product.update!(name: 'test') } }

    context 'when search_params is nil' do
      it 'excludes archived products' do
        expect(export.scope).to include(test_product)
        expect(export.scope).not_to include(archived_product)
      end
    end

    context 'when search_params is present' do
      let(:export) { described_class.new(store: store, search_params: { name: 'test' }) }

      it 'includes all products' do
        expect(export.scope).to include(test_product)
        expect(export.scope).to include(archived_product)
      end
    end
  end

  describe '#generate' do
    let(:seller) { spree_sellers(:northwind) }
    let(:product) { spree_products(:shirt).tap { |product| product.update!(seller: seller) } }
    let(:seller_location) do
      Spree::StockLocation.create!(
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        store: store,
        seller: seller,
        name: 'Seller Shed'
      )
    end

    before do
      product.default_variant.update!(sku: 'SHED-MUG', track_inventory: true)
      product.default_variant.set_stock(12, false, store.default_stock_location)
      product.default_variant.set_stock(7, false, seller_location)
    end

    it "writes only a seller's own stock on the seller's export" do
      export = described_class.new(store: store, seller: seller)
      export.save!
      export.generate

      rows = CSV.parse(export.attachment.download, headers: true)
      expect(rows.map { |row| row.values_at('sku', 'inventory_count', 'stock_location') }).to eq [['SHED-MUG', '7', nil]]
    end

    it "never reads the marketplace's warehouse when the seller has no active location" do
      seller_location.update!(active: false)
      export = described_class.new(store: store, seller: seller)
      export.save!
      export.generate

      rows = CSV.parse(export.attachment.download, headers: true)
      expect(rows.pluck('inventory_count')).not_to include('12')
    end

    it "leaves out a seller's inactive locations, which their import refuses" do
      closed = Spree::StockLocation.create!(
        country_code: 'US',
        state_code: 'NY',
        backorderable_default: true,
        propagate_all_variants: false,
        store: store,
        seller: seller,
        name: 'Closed Shed',
        active: false
      )
      product.default_variant.set_stock(3, false, closed)
      export = described_class.new(store: store, seller: seller)
      export.save!
      export.generate

      rows = CSV.parse(export.attachment.download, headers: true)
      expect(rows.pluck('stock_location')).not_to include('Closed Shed')
    end

    it 'filters a seller export only on custom fields the seller can see' do
      hidden = Spree::CustomFieldDefinition.create!(
        label: 'Custom Field',
        store: store,
        resource_type: 'Spree::Product',
        namespace: 'internal',
        key: 'margin',
        field_type: 'Spree::CustomFields::ShortText',
        searchable: true,
        storefront_visible: false
      )
      product.set_custom_field(hidden, 'low')
      export = described_class.new(store: store, seller: seller, search_params: { "cf_#{hidden.filter_key}_eq" => 'nope' }.to_json)

      expect(export.records_to_export).to include(product)
    end

    it "writes the product's gallery images so a re-import keeps them" do
      media = Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: product)
      export = described_class.new(store: store)
      export.save!
      export.generate

      row = CSV.parse(export.attachment.download, headers: true).find { |csv_row| csv_row['sku'] == 'SHED-MUG' }
      expect(row['image1_src']).to end_with(media.filename.to_s)
    end
  end

  # The job runs in the locale of whatever asked for the export — a request in
  # the store's own language, or the application's default.
  describe "#generate for a store whose default locale is not the application's" do
    let(:dutch_store) { spree_stores(:other) }

    let!(:product) do
      dutch_store.default_market.update!(default_locale: 'nl', supported_locales: 'nl,en')
      Spree::Product.create!(
        sku: 'PRODUCT-1',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        store: dutch_store.reload,
        name: 'Fiets',
        description: 'Een stadsfiets'
      )
    end

    %i[nl en].each do |job_locale|
      it "writes the product names and descriptions when the job runs in #{job_locale}" do
        export = described_class.new(store: dutch_store)
        export.save!
        I18n.with_locale(job_locale) { export.generate }

        rows = CSV.parse(export.attachment.download, headers: true)
        expect(rows.map { |row| row.values_at('name', 'description') }).to contain_exactly(
          ['Fiets', 'Een stadsfiets'], *spree_products(:elsewhere, :other_elsewhere).map { |other| [other.name, other.description] }
        )
      end
    end

    # The admin filtered a list shown in English; the export holds the rows
    # that list showed, written in the store's own language.
    it 'selects rows by a translated filter in the locale it was asked for in' do
      product.translations.create!(locale: 'en', name: 'Bicycle')
      export = described_class.new(store: dutch_store, search_params: { name_cont: 'Bicycle' })
      export.save!
      I18n.with_locale(:en) { export.generate }

      rows = CSV.parse(export.attachment.download, headers: true)
      expect(rows.pluck('name')).to eq ['Fiets']
    end

    it "does not leave the exported store's content locale behind" do
      export = described_class.new(store: dutch_store)
      export.save!
      I18n.with_locale(:nl) { export.generate }

      expect(Spree::Current.attributes[:content_locale]).to be_nil
    end
  end

  describe '#csv_headers' do
    let(:base_headers) do
      %w[
        product_id
        sku
        name
        slug
        status
        seller_name
        description
        meta_title
        meta_description
        meta_keywords
        tags
        labels
        price
        compare_at_price
        currency
        width
        height
        depth
        dimensions_unit
        weight
        weight_unit
        available_on
        discontinue_on
        track_inventory
        inventory_count
        inventory_backorderable
        stock_location
        tax_category
        product_type
        image1_src
        image2_src
        image3_src
        option1_name
        option1_value
        option2_name
        option2_value
        option3_name
        option3_value
        category1
        category2
        category3
        channels
      ]
    end

    context 'when no custom_fields' do
      it 'returns product variant headers without properties' do
        expect(export.csv_headers).to eq(base_headers)
      end
    end

    context 'when custom_fields exist' do
      let!(:custom_field_definition) do
        Spree::CustomFieldDefinition.create!(
          label: 'Custom Field',
          field_type: 'Spree::CustomFields::ShortText',
          storefront_visible: true,
          resource_type: 'Spree::Product',
          namespace: 'custom',
          key: 'field1'
        )
      end

      it 'includes custom_field headers' do
        expect(export.csv_headers).to eq(base_headers + ['custom_field.custom.field1'])
      end
    end
  end
end
