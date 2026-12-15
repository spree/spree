require 'spec_helper'

RSpec.describe 'Shopify import presets' do
  let(:store) { Spree::Store.default }

  def fixture(name)
    Spree::Core::Engine.root.join('spec', 'fixtures', 'files', 'shopify', name).read
  end

  def headers(name)
    CSV.parse_line(fixture(name))
  end

  def run_import(factory, file, **attributes)
    import = create(factory, store: store, **attributes)
    import.attachment.attach(io: StringIO.new(fixture(file)), filename: file, content_type: 'text/csv')
    import.update!(preferred_inline: true)
    Spree.import_start_mapping_workflow.call(import: import)
    yield import.reload if block_given?
    Spree.import_complete_mapping_workflow.call(import: import.reload)
    import.reload
  end

  describe Spree::ImportPresets::Shopify::Products do
    it 'recognises both header sets, and no customers file' do
      expect(described_class.detect(headers('products_current.csv'))).to be_positive
      expect(described_class.detect(headers('products_legacy.csv'))).to be_positive
      expect(described_class.detect(headers('customers_current.csv'))).to eq(0)
      expect(described_class.detect(%w[slug sku name price])).to eq(0)
    end

    it 'translates values Spree reads differently' do
      preset = described_class.new(options: { 'currency' => 'EUR' })

      result = preset.transform(
        { 'price' => '10', 'barcode' => 'gtin:012;upc:345', 'weight' => '250', 'track_inventory' => '',
          'inventory_backorderable' => 'continue', 'option1_name' => 'Title', 'option1_value' => 'Default Title', 'status' => 'Active' },
        {}
      )

      expect(result).to include('currency' => 'EUR', 'barcode' => '012', 'weight' => '250', 'weight_unit' => 'g',
                                'track_inventory' => 'false', 'inventory_backorderable' => 'true', 'status' => 'active',
                                'option1_name' => nil, 'option1_value' => nil)
    end

    it 'changes nothing on an image-only row but its image' do
      row = { 'slug' => 'tee', 'image1_src' => 'x.jpg', 'track_inventory' => '' }
      result = described_class.new(options: { 'currency' => 'EUR' }).transform(row, {})

      expect(result['track_inventory']).to eq('')
    end

    it 'maps metafield columns to custom fields and leaves the quantity out for several locations' do
      import = build(:product_import, store: store)

      aliases = described_class.columns_for(import, ['Material (product.metafields.custom.material)'])
      expect(aliases['custom_field.custom.material']).to eq(['Material (product.metafields.custom.material)'])
      expect(described_class.unavailable_fields(import)).to eq([])

      create(:stock_location)
      create(:stock_location)
      expect(described_class.unavailable_fields(import)).to eq(%w[inventory_count])
    end

    %w[products_current.csv products_legacy.csv].each do |file|
      context "importing #{file}" do
        let!(:import) do
          run_import(:product_import, file) { |import| import.update!(options: { 'currency' => 'EUR' }) }
        end

        it 'detects the preset and maps the columns' do
          mapped = import.mappings.mapped.to_h { |mapping| [mapping.schema_field, mapping.file_column] }

          expect(import.preset).to eq('shopify')
          expect(import.preferred_skip_events).to be(true)
          expect(mapped.keys).to include('slug', 'sku', 'name', 'price', 'barcode', 'cost_price', 'weight', 'image1_src', 'variant_image_src')
          expect(mapped.keys).not_to include('currency', 'weight_unit')
        end

        it 'imports every row' do
          expect(import.status).to eq('completed')
          expect(import.rows.failed.pluck(:validation_errors)).to eq([])
        end

        it 'builds the multi-variant product from rows naming its options once' do
          shirt = store.products.find_by!(slug: 'linen-shirt')
          small = shirt.variants.find_by!(sku: 'LS-S')
          medium = shirt.variants.find_by!(sku: 'LS-M')

          expect(shirt.name).to eq('Linen Shirt')
          expect(shirt.variants.count).to eq(2)
          expect(medium.option_values.map(&:label)).to eq(['M'])
          expect(medium.option_values.first.option_type.label).to eq('Size')
          expect(small.amount_in('EUR')).to eq(BigDecimal('49'))
          expect(small.compare_at_amount_in('EUR')).to eq(BigDecimal('59'))
          expect(small.cost_price).to eq(BigDecimal('20.5'))
          expect(small.weight).to eq(BigDecimal('250'))
          expect(small.weight_unit).to eq('g')
          expect(small.barcode).to eq('0123456789012')
          expect(small.track_inventory).to be(true)
        end

        it 'imports a single-variant product without the placeholder option' do
          mug = store.products.find_by!(slug: 'stoneware-mug')

          expect(mug.status).to eq('draft')
          expect(mug.option_types).to be_empty
          expect(mug.default_variant.sku).to eq('MUG-1')
          expect(mug.default_variant.track_inventory).to be(false)
          expect(mug.default_variant.weight).to eq(BigDecimal('450'))
        end

        it 'queues every image, with its position and alt text, and links the variant image' do
          shirt = store.products.find_by!(slug: 'linen-shirt')
          small = shirt.variants.find_by!(sku: 'LS-S')

          expect(Spree::Imports::SaveImageJob).to have_been_enqueued.
            with(shirt.id, 'https://cdn.example.com/linen-detail.jpg', { position: 3, alt: 'Linen shirt detail', skip_events: true })
          expect(Spree::Imports::SaveImageJob).to have_been_enqueued.
            with(shirt.id, 'https://cdn.example.com/linen-back.jpg', { position: 2, alt: 'Linen shirt back', skip_events: true })
          expect(Spree::Imports::SaveImageJob).to have_been_enqueued.
            with(shirt.id, 'https://cdn.example.com/linen-s.jpg', { variant_id: small.id, skip_events: true })
        end
      end
    end

    it 'creates no duplicate variants when the file is imported again' do
      run_import(:product_import, 'products_current.csv')
      shirt = store.products.find_by!(slug: 'linen-shirt')

      expect { run_import(:product_import, 'products_current.csv') }.not_to(change { shirt.variants.reload.count })
    end
  end

  describe Spree::ImportPresets::Shopify::Customers do
    it 'recognises both header sets, and no products file' do
      expect(described_class.detect(headers('customers_current.csv'))).to be_positive
      expect(described_class.detect(headers('customers_legacy.csv'))).to be_positive
      expect(described_class.detect(headers('products_current.csv'))).to eq(0)
      expect(described_class.detect(%w[email first_name])).to eq(0)
    end

    %w[customers_current.csv customers_legacy.csv].each do |file|
      it "imports #{file}" do
        import = run_import(:customer_import, file)

        expect(import.preset).to eq('shopify')
        expect(import.rows.failed.pluck(:validation_errors)).to eq([])
        ann = Spree.customer_class.find_by!(email: 'ann@example.com')
        expect(ann).to have_attributes(first_name: 'Ann', last_name: 'Lee', accepts_email_marketing: true, phone: '+15185550100')
        expect(ann.tag_list).to contain_exactly('vip', 'wholesale')
        expect(ann.bill_address).to have_attributes(company: 'Lee Studio', address1: '1 Main St', city: 'Albany', zipcode: '02134')
        expect(ann.bill_address.state.abbr).to eq('NY')
        expect(Spree.customer_class.find_by!(email: 'bob@example.com').accepts_email_marketing).to be(false)
      end
    end
  end
end
