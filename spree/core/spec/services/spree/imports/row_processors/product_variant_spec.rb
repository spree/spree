require 'spec_helper'

RSpec.describe Spree::Imports::RowProcessors::ProductVariant, type: :service do
  include ActiveJob::TestHelper

  subject { described_class.new(row) }

  let(:store) { Spree::Store.default }
  let(:import) { create(:product_import, store: store) }
  let(:row) { create(:import_row, import: import, data: row_data.to_json) }
  let(:csv_row_headers) { Spree::ImportSchemas::Products.new.headers }
  let(:variant) { subject.process! }

  before do
    Spree.import_start_mapping_workflow.call(import: import)
    # Manually map fields since there's no CSV file attached
    import.mappings.find_by(schema_field: 'tax_category')&.update(file_column: 'tax_category')
    import.mappings.find_by(schema_field: 'product_type')&.update(file_column: 'product_type')
  end

  # Matches how our production import will pass attributes
  def csv_row_hash(attrs = {})
    csv_row_headers.index_with { |header| attrs[header] }
  end

  context 'when importing measurements' do
    let(:product) { subject.process! }

    let(:row_data) do
      csv_row_hash(
        'slug' => 'measured-kettle',
        'name' => 'Measured Kettle',
        'price' => '10.00',
        'weight' => '19.8',
        'weight_unit' => 'lb',
        'width' => '13.8',
        'height' => '15.7',
        'depth' => '11.8',
        'dimensions_unit' => 'in'
      )
    end

    before do
      %w[weight weight_unit width height depth dimensions_unit].each do |field|
        import.mappings.find_by(schema_field: field)&.update(file_column: field)
      end
    end

    # The units are stored, not just the numbers: read back through the model's
    # fallback they would answer the store's own unit either way, so an import
    # that dropped them looked correct everywhere except the editor, which
    # shows the raw column so a save cannot stamp one store's unit on a row.
    context 'with a number written with a thousands separator' do
      let(:row_data) { csv_row_hash('slug' => 'grouped-kettle', 'name' => 'Grouped Kettle', 'price' => '1,599.99') }

      it 'fails the row naming the column instead of saving 1' do
        expect { described_class.new(row) }.to raise_error(ArgumentError, 'price must be a number like 16.50, got 1,599.99.')
        expect(Spree::Product.find_by(slug: 'grouped-kettle')).to be_nil
      end
    end

    it 'stores the units the file declared alongside the measurements' do
      default_variant = product.default_variant

      expect(default_variant.weight.to_f).to eq 19.8
      expect(default_variant[:weight_unit]).to eq 'lb'
      expect(default_variant.width.to_f).to eq 13.8
      expect(default_variant.height.to_f).to eq 15.7
      expect(default_variant.depth.to_f).to eq 11.8
      expect(default_variant[:dimensions_unit]).to eq 'in'
    end

    context 'when the file declares no units' do
      let(:row_data) do
        csv_row_hash(
          'slug' => 'unitless-kettle',
          'name' => 'Unitless Kettle',
          'price' => '10.00',
          'weight' => '19.8',
          'width' => '13.8'
        )
      end

      it 'leaves the columns blank rather than guessing' do
        default_variant = product.default_variant

        expect(default_variant[:weight_unit]).to be_nil
        expect(default_variant[:dimensions_unit]).to be_nil
      end
    end
  end

  context 'when importing carton packing details' do
    let!(:carton) { create(:package_type, store: store, kind: 'carton', name: 'Large carton') }
    let(:product) { subject.process! }

    let(:row_data) do
      csv_row_hash(
        'slug' => 'packed-shirt',
        'name' => 'Packed Shirt',
        'price' => '10.00',
        'carton' => 'Large carton',
        'units_per_carton' => '12',
        'carton_weight' => '9.5',
        'cartons_per_pallet' => '40'
      )
    end

    before do
      %w[carton units_per_carton carton_weight cartons_per_pallet].each do |field|
        import.mappings.find_by(schema_field: field)&.update(file_column: field)
      end
    end

    it 'resolves the carton by name and records the packing chain' do
      default_variant = product.default_variant

      expect(default_variant.carton_package_type).to eq(carton)
      expect(default_variant.units_per_carton).to eq 12
      expect(default_variant.carton_weight.to_f).to eq 9.5
      expect(default_variant.cartons_per_pallet).to eq 40
      expect(default_variant.units_per_pallet).to eq 480
    end

    context 'when the named carton belongs to another store' do
      let!(:carton) { create(:package_type, store: create(:store), kind: 'carton', name: 'Large carton') }

      it 'leaves the variant unpacked rather than reaching across stores' do
        expect(product.default_variant.carton_package_type).to be_nil
      end
    end

    # A seller's spreadsheet names their own cartons and the marketplace's
    # shared ones, never another seller's
    # (docs/plans/6.0-seller-package-types.md).
    context 'when a seller imports' do
      let(:seller) { create(:seller, store: store) }
      let(:import) { create(:product_import, store: store, seller: seller) }

      it 'packs into the marketplace’s carton when the seller has none of that name' do
        expect(product.default_variant.carton_package_type).to eq(carton)
      end

      it 'prefers the seller’s own carton over a marketplace carton of the same name' do
        sellers_own = create(:package_type, store: store, seller: seller, kind: 'carton', name: 'Large carton')

        expect(product.default_variant.carton_package_type).to eq(sellers_own)
      end

      it 'leaves the variant unpacked rather than reaching for another seller’s carton' do
        carton.update!(seller: create(:seller, store: store))

        expect(product.default_variant.carton_package_type).to be_nil
      end
    end
  end

  context 'when importing a product row' do
    let(:product) { subject.process! }

    let(:row_data) do
      csv_row_hash(
        'slug' => 'denim-shirt',
        'name' => 'Denim Shirt',
        'status' => 'draft',
        'description' => 'Adipisci sapiente velit nihil ullam. Placeat cumque ipsa cupiditate velit magni sapiente mollitia dolorum. Veritatis esse illo eos perferendis. Perspiciatis vel iusto odio eveniet quam officia quidem. Fugiat a ipsum tempore optio accusantium autem in fugit.',
        'price' => '62.99',
        'currency' => 'USD',
        'weight' => '0.0',
        'inventory_count' => '100',
        'inventory_backorderable' => 'true',
        'tags' => 'ECO, Gold'
      )
    end

    it 'creates a product and sets correct attributes' do
      default_variant = product.default_variant

      expect(product).to be_persisted
      expect(product.slug).to eq 'denim-shirt'
      expect(product.name).to eq 'Denim Shirt'
      expect(product.status).to eq 'draft'
      expect(product.description).to eq row_data['description']
      expect(product.store).to eq(store)
      expect(default_variant.sku).to be_blank
      expect(default_variant.price_in('USD').amount.to_f).to eq 62.99
      expect(default_variant.weight.to_f).to eq 0.0
      expect(default_variant.stock_levels.first.count_on_hand).to eq 100
      expect(default_variant.stock_levels.first.backorderable).to eq true
      expect(default_variant.stock_levels.first.stock_location).to eq store.default_stock_location
    end

    it 'enqueues AssignTagsJob' do
      expect { subject.process! }.to have_enqueued_job(Spree::Imports::AssignTagsJob).with(anything, 'ECO, Gold')
    end

    # The description column holds HTML: the cell is stored as-is, sanitized.
    it 'sanitizes the description cell' do
      row_data['description'] = '<p>Soft cotton</p><script>alert(1)</script>'

      subject.process!

      expect(Spree::Product.find_by(slug: 'denim-shirt').description).to eq('<p>Soft cotton</p>')
    end

    it 'does not touch the store when associating the product' do
      expect { subject.process! }.not_to change { store.reload.updated_at }
    end

    it 'publishes the product to the store default channel' do
      expect(product.channels).to contain_exactly(store.default_channel)
    end

    # The product commits before its variant: a row that fails on the variant
    # leaves the product behind, and the retry must be allowed to finish it.
    context 'when a row that created the product failed and updating existing records is off' do
      let!(:taken) { create(:product, store: store).default_variant.tap { |variant| variant.update_columns(sku: 'DS-M') } }

      before do
        import.update!(update_existing: false)
        row_data.merge!('sku' => 'DS-M', 'option1_name' => 'Size', 'option1_value' => 'M')
      end

      it 'finishes the product on retry' do
        row.process!
        expect(row.reload.status).to eq('failed')

        taken.update_columns(sku: 'OTHER')
        row.process!

        expect(row.reload.status).to eq('completed')
        expect(Spree::Product.find_by!(slug: 'denim-shirt').variants.pluck(:sku)).to eq(['DS-M'])
      end
    end

    context 'when the store has no default channel' do
      # Simulate a store that predates channels: delete_all skips the
      # before_destroy guard that protects the default channel.
      before { store.channels.delete_all }

      it 'imports the product without publishing it to any channel' do
        expect(product).to be_persisted
        expect(product.channels).to be_empty
      end
    end

    context 'when updating an existing product' do
      let!(:existing_product) { create(:product, slug: 'denim-shirt', name: 'Old Name') }

      before do
        stock_level = existing_product.default_variant.stock_levels.find_or_initialize_by(stock_location: store.default_stock_location)
        stock_level.count_on_hand = 50
        stock_level.backorderable = false
        stock_level.save!
      end

      it 'updates inventory_count and inventory_backorderable' do
        stock_level = existing_product.default_variant.stock_levels.find_by(stock_location: store.default_stock_location)
        expect(stock_level.count_on_hand).to eq 50
        expect(stock_level.backorderable).to eq false

        subject.process!

        stock_level.reload
        expect(stock_level.count_on_hand).to eq 100
        expect(stock_level.backorderable).to eq true
        expect(existing_product.reload.name).to eq 'Denim Shirt'
      end

      it 'leaves the existing channel publication untouched' do
        expect { subject.process! }.not_to change { existing_product.reload.channels.to_a }
      end

      context 'when updating existing records is off' do
        before do
          existing_product.update_columns(created_at: 1.day.ago)
          import.update!(update_existing: false)
        end

        it 'skips the product and its variant rows' do
          expect { described_class.new(row) }.to raise_error(Spree::Imports::RowSkipped)

          variant_data = csv_row_hash('slug' => 'denim-shirt', 'sku' => 'DS-L', 'option1_name' => 'Size', 'option1_value' => 'L')
          variant_row = create(:import_row, import: import, row_number: 2, data: variant_data.to_json)
          expect { described_class.new(variant_row) }.to raise_error(Spree::Imports::RowSkipped)
          expect(existing_product.reload.name).to eq('Old Name')
        end
      end
    end

    # Slugs are unique across the installation, so the row cannot claim it —
    # but it must never resolve onto the other store's product either.
    context "when another store's product has that slug" do
      let!(:foreign_product) { create(:product, slug: 'denim-shirt', name: 'Old Name', store: create(:store)) }

      it "refuses the row rather than editing the other store's product" do
        expect { subject }.to raise_error(ActiveRecord::RecordInvalid, /Slug/)
        expect(foreign_product.reload.name).to eq('Old Name')
      end
    end

    context 'when tags are not present' do
      it 'does not enqueue AssignTagsJob' do
        row_data['tags'] = nil

        expect { subject.process! }.not_to have_enqueued_job(Spree::Imports::AssignTagsJob)
      end
    end
  end

  context 'when importing a variant row with options' do
    let!(:product) do
      # Pre-create the product and associate to the store
      p = create(:product, slug: 'denim-shirt', name: 'Denim Shirt')
      # Add Color and Size option types
      color = create(:option_type, name: 'color', label: 'Color')
      size = create(:option_type, name: 'size', label: 'Size')
      p.option_types << color
      p.option_types << size
      p
    end

    let(:row_data) do
      csv_row_hash(
        'slug' => 'denim-shirt',
        'sku' => 'DENIM-SHIRT-XS-BLUE',
        'price' => '62.99',
        'currency' => 'USD',
        'weight' => '0.0',
        'inventory_count' => '100',
        'inventory_backorderable' => 'true',
        'option1_name' => 'Color',
        'option1_value' => 'Blue',
        'option2_name' => 'Size',
        'option2_value' => 'XS',
      )
    end

    it 'assigns to existing product and creates/re-uses option values' do
      expect(variant).to be_persisted
      expect(variant.sku).to eq 'DENIM-SHIRT-XS-BLUE'
      expect(variant.price_in('USD').amount.to_f).to eq 62.99

      expect(variant.option_values.map(&:label).sort).to contain_exactly('Blue', 'XS')

      # Option values should exist for those names
      color_option_type = Spree::OptionType.search_by_name('Color').first
      size_option_type = Spree::OptionType.search_by_name('Size').first
      expect(color_option_type).to be_present
      expect(size_option_type).to be_present
      expect(color_option_type.option_values.find_by(label: 'Blue')).to be_present
      expect(size_option_type.option_values.find_by(label: 'XS')).to be_present
    end

    context 'when an existing option value contains the imported one as a substring' do
      let(:color) { Spree::OptionType.find_by!(name: 'color') }
      let!(:black_and_red) { create(:option_value, name: 'black-and-red', label: 'Black and Red', option_type: color) }
      let!(:red) { create(:option_value, name: 'red', label: 'Red', option_type: color) }

      let(:row_data) { super().merge('option1_value' => 'Red') }

      it 'picks the exactly matching option value' do
        expect(variant.option_values).to include(red)
        expect(variant.option_values).not_to include(black_and_red)
      end

      it 'does not create a duplicate option value' do
        expect { subject.process! }.not_to change { color.option_values.count }
      end
    end

    context 'when an existing option type contains the imported one as a substring' do
      let!(:color_family) { create(:option_type, name: 'color-family', label: 'Color Family', store: store) }

      it 'picks the exactly matching option type' do
        expect(variant.option_values.map(&:option_type)).not_to include(color_family)
        expect(variant.option_values.map { |ov| ov.option_type.label }).to include('Color')
      end
    end

    context 'when another store has an option type with the same name' do
      let!(:foreign_fabric) { create(:option_type, name: 'fabric', label: 'Fabric', store: create(:store)) }
      let(:row_data) { super().merge('option3_name' => 'Fabric', 'option3_value' => 'Cotton') }

      it "creates the option type in the import's store" do
        fabric = variant.option_values.find_by(label: 'Cotton').option_type

        expect(fabric).not_to eq(foreign_fabric)
        expect(fabric.store).to eq(store)
      end
    end

    context 'when a concurrent worker has already created the option type/value' do
      # Simulates two Sidekiq workers racing on the same option name during a CSV import.
      # Force with_name to miss on the initial lookup so create! runs, then return
      # real results on retry so the rescue path can find the peer's record.
      # Option values don't need stubbing — they don't exist yet, so with_name
      # naturally misses and create! succeeds.
      before do
        seen_option_types = Set.new
        allow(Spree::OptionType).to receive(:with_name).and_wrap_original do |original, query|
          seen_option_types.add?(query) ? Spree::OptionType.none : original.call(query)
        end
      end

      it 'recovers from the AR uniqueness validator and reuses existing records' do
        expect { subject.process! }.not_to raise_error
        expect(variant.option_values.map(&:label).sort).to contain_exactly('Blue', 'XS')
        expect(Spree::OptionType.where(name: 'color').count).to eq 1
        expect(Spree::OptionType.where(name: 'size').count).to eq 1
      end

      context 'when the create! reaches the DB and the unique index rejects it' do
        # Mirrors the production race: validator passed (peer not committed yet) but
        # the INSERT collides at the DB once the peer commits. Pre-create the peer rows
        # so find_by!/with_name can locate them on retry.
        # Option values are pre-created, so with_name naturally finds them.
        let!(:color_blue) { create(:option_value, name: 'Blue', label: 'Blue', option_type: Spree::OptionType.find_by(name: 'color')) }
        let!(:size_xs) { create(:option_value, name: 'XS', label: 'XS', option_type: Spree::OptionType.find_by(name: 'size')) }

        before do
          allow(Spree::OptionType).to receive(:create!).and_raise(ActiveRecord::RecordNotUnique)
        end

        it 'recovers and reuses existing records' do
          expect { subject.process! }.not_to raise_error
          expect(variant.option_values.map(&:label).sort).to contain_exactly('Blue', 'XS')
          expect(Spree::OptionType.where(name: 'color').count).to eq 1
          expect(Spree::OptionType.where(name: 'size').count).to eq 1
          expect(Spree::OptionValue.where(name: 'blue').count).to eq 1
          expect(Spree::OptionValue.where(name: 'xs').count).to eq 1
        end
      end

      context 'when a concurrent worker causes a ProductOptionType uniqueness conflict' do
        before do
          # Stub find_or_create_by! to raise RecordInvalid with a product_id taken error,
          # simulating a peer worker that committed the same product-option_type association.
          record = Spree::ProductOptionType.new(product: product)
          record.errors.add(:product_id, :taken)
          allow(Spree::ProductOptionType).to receive(:find_or_create_by!).and_raise(ActiveRecord::RecordInvalid.new(record))
          allow(Spree::ProductOptionType).to receive(:find_by!).and_call_original
        end

        it 'recovers and reuses the existing product option type' do
          expect { subject.process! }.not_to raise_error
          expect(variant.option_values.map(&:label).sort).to contain_exactly('Blue', 'XS')
        end
      end
    end

    context 'when importing a variant row for existing variant' do
      let(:color_option_type) { Spree::OptionType.find_by(name: 'color') || create(:option_type, name: 'color', label: 'Color') }
      let(:size_option_type) { Spree::OptionType.find_by(name: 'size') || create(:option_type, name: 'size', label: 'Size') }
      let(:blue_option_value) { create(:option_value, name: 'Blue', label: 'Blue', option_type: color_option_type) }
      let(:xs_option_value) { create(:option_value, name: 'XS', label: 'XS', option_type: size_option_type) }
      let!(:variant) { create(:variant, product: product, sku: 'DENIM-SHIRT-XS-BLUE', price: 50.99, option_values: [blue_option_value, xs_option_value]) }

      it 'updates the variant' do
        expect { subject.process! }.to change { variant.reload.amount_in(variant.cost_currency) }.from(50.99).to(62.99)
        expect(variant.option_values.map(&:label).sort).to contain_exactly('Blue', 'XS')
      end

      it 'does not leave orphaned option value variants behind on re-import' do
        subject.process!

        expect(Spree::OptionValueVariant.where(variant_id: nil)).to be_empty
        expect(variant.reload.option_values.map(&:label)).to contain_exactly('Blue', 'XS')
      end

      it 'still allows a new variant to reuse the same option values after a re-import' do
        subject.process!

        other_data = csv_row_hash(row_data.merge('sku' => 'DENIM-SHIRT-XS-BLUE-2'))
        other_row = create(:import_row, import: import, data: other_data.to_json)
        expect { described_class.new(other_row).process! }.not_to raise_error
      end

      context 'when updating inventory values' do
        before do
          stock_level = variant.stock_levels.find_or_initialize_by(stock_location: store.default_stock_location)
          stock_level.count_on_hand = 50
          stock_level.backorderable = false
          stock_level.save!
        end

        it 'updates inventory_count and inventory_backorderable' do
          stock_level = variant.stock_levels.find_by(stock_location: store.default_stock_location)
          expect(stock_level.count_on_hand).to eq 50
          expect(stock_level.backorderable).to eq false

          subject.process!

          stock_level.reload
          expect(stock_level.count_on_hand).to eq 100
          expect(stock_level.backorderable).to eq true
        end
      end
    end
  end

  context 'when importing price-only rows in a different currency' do
    let(:color_option_type) { create(:option_type, name: 'color', label: 'Color') }
    let(:blue_option_value) { create(:option_value, name: 'Blue', label: 'Blue', option_type: color_option_type) }

    let!(:product) do
      p = create(:product, slug: 'denim-shirt', name: 'Denim Shirt')
      p.option_types << color_option_type
      p
    end

    let!(:existing_variant) do
      create(:variant, product: product, sku: 'DENIM-SHIRT-BLUE', price: 62.99, option_values: [blue_option_value])
    end

    let(:row_data) do
      csv_row_hash(
        'slug' => 'denim-shirt',
        'sku' => 'DENIM-SHIRT-BLUE',
        'price' => '58.99',
        'currency' => 'EUR'
      )
    end

    it 'adds the new currency price to the existing variant' do
      result = subject.process!

      expect(result).to eq existing_variant
      expect(result.prices.base_prices.count).to eq 2
      expect(result.price_in('USD').amount.to_f).to eq 62.99
      expect(result.price_in('EUR').amount.to_f).to eq 58.99
    end

    it 'does not create a new variant' do
      expect { subject.process! }.not_to change { product.variants.count }
    end

    it 'preserves option values on the variant' do
      subject.process!
      expect(existing_variant.reload.option_values.map(&:label)).to eq ['Blue']
    end

    it 'preserves product taxons' do
      clothing_category = create(:category, name: 'Clothing')
      product.update!(categories: [clothing_category])

      subject.process!
      expect(product.reload.categories).to eq [clothing_category]
    end

    it 'preserves product custom_fields' do
      create(:custom_field_definition, namespace: 'custom', key: 'brand', label: 'Brand',
                                     resource_type: 'Spree::Product', field_type: 'Spree::CustomFields::ShortText')
      product.set_custom_field('custom.brand', 'Awesome Brand')
      expect(product.reload.custom_fields.count).to eq 1

      subject.process!

      product.reload
      expect(product.custom_fields.count).to eq 1
      expect(product.get_custom_field('custom.brand').value).to eq 'Awesome Brand'
    end

    context 'with compare_at_price' do
      let(:row_data) do
        csv_row_hash(
          'slug' => 'denim-shirt',
          'sku' => 'DENIM-SHIRT-BLUE',
          'price' => '49.99',
          'compare_at_price' => '58.99',
          'currency' => 'EUR'
        )
      end

      it 'sets compare_at_amount for the new currency' do
        subject.process!

        eur_price = existing_variant.price_in('EUR')
        expect(eur_price.amount.to_f).to eq 49.99
        expect(eur_price.compare_at_amount.to_f).to eq 58.99
      end
    end

    context 'when updating an existing currency price' do
      before do
        existing_variant.set_price('EUR', 55.99)
      end

      let(:row_data) do
        csv_row_hash(
          'slug' => 'denim-shirt',
          'sku' => 'DENIM-SHIRT-BLUE',
          'price' => '58.99',
          'currency' => 'EUR'
        )
      end

      it 'updates the existing price' do
        expect { subject.process! }.not_to change { existing_variant.prices.base_prices.count }
        expect(existing_variant.price_in('EUR').amount.to_f).to eq 58.99
      end
    end
  end

  context 'when importing stock-only rows for a named location' do
    let!(:product) { create(:product, slug: 'mug', name: 'Mug') }
    let!(:existing_variant) { product.default_variant.tap { |variant| variant.update!(sku: 'MUG', track_inventory: true) } }
    let!(:warehouse) { create(:stock_location, store: store, name: 'Warehouse B') }
    let(:location_name) { '  warehouse   b ' }

    let(:row_data) do
      csv_row_hash(
        'slug' => 'mug',
        'sku' => 'MUG',
        'inventory_count' => '5',
        'inventory_backorderable' => 'true',
        'stock_location' => location_name
      )
    end

    before do
      %w[inventory_count inventory_backorderable stock_location].each do |field|
        import.mappings.find_by(schema_field: field)&.update(file_column: field)
      end
      existing_variant.set_stock(12, false, store.default_stock_location)
    end

    def count_at(location)
      existing_variant.stock_levels.find_by(stock_location: location)&.count_on_hand
    end

    it 'sets the stock at that location only, matching the name as the location stores it' do
      subject.process!

      expect(count_at(warehouse)).to eq 5
      expect(existing_variant.stock_levels.find_by(stock_location: warehouse).backorderable).to be true
      expect(count_at(store.default_stock_location)).to eq 12
    end

    context 'when no location has that name' do
      let(:row_data) do
        csv_row_hash('slug' => 'mug', 'name' => 'Renamed Mug', 'sku' => 'MUG', 'price' => '99.00',
                     'inventory_count' => '5', 'stock_location' => 'Nowhere')
      end

      before { import.mappings.find_by(schema_field: 'name')&.update(file_column: 'name') }

      it 'fails the row before writing anything' do
        expect { subject.process! }.to raise_error(ArgumentError, 'You have no stock location named Nowhere.')
        expect(product.reload.name).to eq 'Mug'
        expect(existing_variant.reload.price_in(store.default_currency).amount.to_f).not_to eq 99.0
      end
    end

    # The split cartons use: an operator's file names the marketplace's
    # locations, a seller's names their own, so a shared name is never ambiguous.
    context "when the name is a seller's location" do
      let(:seller) { create(:seller, store: store) }
      let!(:warehouse) { create(:stock_location, store: store, seller: seller, name: 'Warehouse B') }

      it "does not reach it for a marketplace product" do
        expect { subject.process! }.to raise_error(ArgumentError, 'You have no stock location named warehouse b.')
      end

      context "and the product is that seller's" do
        # Created first, so only the ordering keeps it from winning the lookup.
        let!(:marketplace_namesake) { create(:stock_location, store: store, name: 'Warehouse B') }
        let!(:warehouse) do
          marketplace_namesake
          create(:stock_location, store: store, seller: seller, name: 'Warehouse B')
        end

        before { product.update!(seller: seller) }

        it "writes to the seller's own location, which wins over the marketplace's namesake as with cartons" do
          subject.process!

          expect(count_at(warehouse)).to eq 5
          expect(count_at(marketplace_namesake)).to be_nil
        end
      end
    end
  end

  context 'when importing a variant row with a new option type/value' do
    let!(:product) do
      create(:product, slug: 'denim-shirt', name: 'Denim Shirt')
    end

    let(:row_data) do
      csv_row_hash(
        'slug' => 'denim-shirt',
        'sku' => 'DENIM-SHIRT-NEW-GREEN',
        'option1_name' => 'Finish',
        'option1_value' => 'Green',
        'price' => '62.99',
        'currency' => 'USD',
      )
    end

    it 'creates a new option type and value as needed' do
      expect do
        subject.process!
      end.to change { Spree::OptionType.where(label: 'Finish').count }.by(1)
        .and change { Spree::OptionValue.where(label: 'Green').count }.by(1)

      variant = subject.process!

      expect(variant.option_values.map(&:label)).to include('Green')
    end
  end

  context 'with images on a product row (no options)' do
    let!(:product) do
      create(:product, slug: 'denim-shirt', name: 'Denim Shirt')
    end

    let(:row_data) do
      csv_row_hash(
        'slug' => 'denim-shirt',
        'image1_src' => 'https://example.com/image1.jpg',
        'image2_src' => 'https://example.com/image2.jpg',
        'image3_src' => 'https://example.com/image3.jpg'
      )
    end

    it 'enqueues SaveImageJob attached to the product (no variant link)' do
      expect { subject.process! }.
        to have_enqueued_job(Spree::Imports::SaveImageJob).exactly(3).times.on_queue(Spree.queues.images).
        and have_enqueued_job(Spree::Imports::SaveImageJob).with(product.id, row_data['image1_src'], {}).
        and have_enqueued_job(Spree::Imports::SaveImageJob).with(product.id, row_data['image2_src'], {}).
        and have_enqueued_job(Spree::Imports::SaveImageJob).with(product.id, row_data['image3_src'], {})
    end
  end

  context 'with images on a variant row' do
    let!(:product) do
      create(:product, slug: 'denim-shirt', name: 'Denim Shirt')
    end
    let!(:option_type) { create(:option_type, name: 'color', label: 'Color') }
    let!(:option_value) { create(:option_value, name: 'blue', label: 'Blue', option_type: option_type) }

    let(:row_data) do
      csv_row_hash(
        'slug' => 'denim-shirt',
        'sku' => 'DENIM-SHIRT-BLUE',
        'price' => '62.99',
        'option1_name' => 'Color',
        'option1_value' => 'Blue',
        'image1_src' => 'https://example.com/blue1.jpg'
      )
    end

    it 'enqueues SaveImageJob attached to the product, linking the variant' do
      result = nil
      expect { result = subject.process! }.
        to have_enqueued_job(Spree::Imports::SaveImageJob).exactly(1).times

      created_variant = result
      expect(created_variant.option_values.map(&:label)).to contain_exactly('Blue')
      expect(Spree::Imports::SaveImageJob).to have_been_enqueued.
        with(product.id, row_data['image1_src'], { variant_id: created_variant.id })
    end
  end

  context 'with image positions, alt text and a variant image column' do
    let!(:product) { create(:product, slug: 'denim-shirt', name: 'Denim Shirt') }

    before do
      %w[image1_position image1_alt image2_alt variant_image_src].each do |field|
        import.mappings.find_by(schema_field: field).update!(file_column: field)
      end
    end

    let(:row_data) do
      csv_row_hash(
        'slug' => 'denim-shirt', 'sku' => 'DS-BLUE', 'option1_name' => 'Color', 'option1_value' => 'Blue',
        'image1_src' => 'https://example.com/a.jpg', 'image1_position' => '4', 'image1_alt' => 'Front',
        'image2_src' => 'https://example.com/b.jpg', 'image2_alt' => 'Back',
        'variant_image_src' => 'https://example.com/blue.jpg'
      )
    end

    it 'keeps the image columns as the gallery and links only the variant image' do
      variant = nil
      expect { variant = subject.process! }.to have_enqueued_job(Spree::Imports::SaveImageJob).exactly(3).times

      expect(Spree::Imports::SaveImageJob).to have_been_enqueued.
        with(product.id, 'https://example.com/a.jpg', { position: 4, alt: 'Front' })
      expect(Spree::Imports::SaveImageJob).to have_been_enqueued.
        with(product.id, 'https://example.com/b.jpg', { position: 5, alt: 'Back' })
      expect(Spree::Imports::SaveImageJob).to have_been_enqueued.
        with(product.id, 'https://example.com/blue.jpg', { variant_id: variant.id })
    end

    it 'saves a variant image that is also a gallery image in one job' do
      row_data['variant_image_src'] = 'https://example.com/a.jpg'

      variant = nil
      expect { variant = subject.process! }.to have_enqueued_job(Spree::Imports::SaveImageJob).exactly(2).times

      expect(Spree::Imports::SaveImageJob).to have_been_enqueued.
        with(product.id, 'https://example.com/a.jpg', { position: 4, alt: 'Front', variant_id: variant.id })
    end
  end

  context 'with a barcode and a cost price' do
    before { %w[barcode cost_price].each { |field| import.mappings.find_by(schema_field: field).update!(file_column: field) } }

    let(:row_data) do
      csv_row_hash('slug' => 'scanned-mug', 'name' => 'Scanned Mug', 'sku' => 'MUG-1', 'price' => '12',
                   'barcode' => ' 0123456789012 ', 'cost_price' => '4.50')
    end

    it 'writes them onto the variant' do
      subject.process!

      variant = Spree::Variant.find_by!(sku: 'MUG-1')
      expect(variant.barcode).to eq('0123456789012')
      expect(variant.cost_price).to eq(BigDecimal('4.50'))
    end
  end

  context 'with variant rows that carry no SKU' do
    let(:first_row_data) do
      csv_row_hash('slug' => 'plain-tee', 'name' => 'Plain Tee', 'price' => '10', 'option1_name' => 'Size', 'option1_value' => 'S')
    end
    let(:row_data) { csv_row_hash('slug' => 'plain-tee', 'price' => '11', 'option1_value' => 'M') }

    def process_data(data, number)
      described_class.new(create(:import_row, import: import, row_number: number, data: data.to_json)).process!
    end

    it "takes a later row's option name from the product, and matches the variant again on a re-import" do
      process_data(first_row_data, 2)
      medium = process_data(row_data, 3)
      product = Spree::Product.find_by!(slug: 'plain-tee')

      expect(medium.option_values.map(&:label)).to eq(['M'])
      expect(medium.option_values.first.option_type.label).to eq('Size')
      expect { process_data(row_data.merge('price' => '12'), 4) }.not_to(change { product.variants.count })
      expect(medium.reload.amount_in(store.default_market.currency)).to eq(BigDecimal('12'))
    end
  end

  context 'when a failed variant row with no option name is retried' do
    let(:product) { create(:product, slug: 'retried-tee', name: 'Retried Tee', store: store) }

    before do
      %w[Color Size].each_with_index do |label, position|
        option_type = create(:option_type, name: "#{label.downcase}-#{product.id}", label: label)
        create(:product_option_type, product: product, option_type: option_type, position: position + 1)
      end
      create(:import_row, import: import, row_number: 2, status: 'completed',
                          data: csv_row_hash('slug' => 'retried-tee', 'option1_name' => 'Size', 'option1_value' => 'S').to_json)
    end

    let(:row) do
      create(:import_row, import: import, row_number: 3, data: csv_row_hash('slug' => 'retried-tee', 'price' => '10', 'option1_value' => 'M').to_json)
    end
    let(:row_data) { {} }

    it 'takes the option name the file gave on the earlier row, not the product order' do
      variant = subject.process!

      expect(variant.option_values.first.option_type.label).to eq('Size')
    end
  end

  context 'with taxons' do
    let!(:product) { create(:product, slug: 'denim-shirt', name: 'Denim Shirt') }

    let(:row_data) do
      csv_row_hash(
        'slug' => 'denim-shirt',
        'category1' => 'Men -> Clothing -> Shirts',
        'category2' => 'Brands -> Awesome Brand',
        'category3' => 'Collections -> Summer -> Shirts'
      )
    end

    it 'enqueues CreateCategoriesJob with category paths' do
      expect {
        subject.process!
      }.to have_enqueued_job(Spree::Imports::CreateCategoriesJob)
        .with(product.id, store.id, ['Men -> Clothing -> Shirts', 'Brands -> Awesome Brand', 'Collections -> Summer -> Shirts'])
        .on_queue(Spree.queues.imports)
    end

    context 'when categories are blank' do
      let(:row_data) do
        csv_row_hash(
          'slug' => 'denim-shirt',
          'name' => 'Denim Shirt',
          'category1' => '',
          'category2' => nil
        )
      end

      it 'enqueues CreateCategoriesJob with empty list to clear taxons' do
        expect {
          subject.process!
        }.to have_enqueued_job(Spree::Imports::CreateCategoriesJob)
          .with(product.id, store.id, [])
      end
    end

    context 'when the file has no category columns' do
      let!(:category) { create(:category, store: store) }

      let(:row_data) do
        csv_row_hash(
          'slug' => 'denim-shirt',
          'name' => 'Denim Shirt',
          'option1_name' => 'Color',
          'option1_value' => 'Blue'
        )
      end

      before do
        product.categories = [category]
        import.mappings.where(schema_field: %w[category1 category2 category3]).update_all(file_column: nil)
      end

      it 'does not enqueue CreateCategoriesJob' do
        expect {
          subject.process!
        }.not_to have_enqueued_job(Spree::Imports::CreateCategoriesJob)
      end

      it 'leaves the existing categories in place' do
        perform_enqueued_jobs { subject.process! }

        expect(product.reload.categories).to contain_exactly(category)
      end
    end

    context 'when importing a variant row' do
      let(:row_data) do
        csv_row_hash(
          'slug' => 'denim-shirt',
          'sku' => 'DENIM-SHIRT-XS-BLUE',
          'price' => '62.99',
          'currency' => 'USD',
          'weight' => '0.0',
          'inventory_count' => '100',
          'inventory_backorderable' => 'true',
          'option1_name' => 'Color',
          'option1_value' => 'Blue',
          'option2_name' => 'Size',
          'option2_value' => 'XS',
        )
      end

      it 'does not enqueue CreateCategoriesJob' do
        expect {
          subject.process!
        }.not_to have_enqueued_job(Spree::Imports::CreateCategoriesJob)
      end
    end
  end

  context 'when importing a variant with all option columns empty' do
    let!(:product) do
      create(:product, slug: 'denim-shirt', name: 'Denim Shirt', sku: 'DENIM-SHIRT-PLAIN')
    end

    let(:row_data) do
      csv_row_hash(
        'slug' => 'denim-shirt',
        'sku' => 'DENIM-SHIRT-PLAIN',
        'price' => '62.99',
        'currency' => 'USD'
      )
    end

    it 'updates the default variant instead of creating a new one' do
      expect { subject.process! }.not_to change { product.reload.variants.count }
      expect(product.default_variant.price_in('USD').amount).to eq(62.99)
    end
  end

  context 'when importing a row with no sku and no options' do
    let!(:product) { create(:product, slug: 'plain-tee', name: 'Plain Tee') }

    let(:row_data) do
      csv_row_hash(
        'slug' => 'plain-tee',
        'weight' => '2.5'
      )
    end

    it 'updates the default variant without creating a new one' do
      expect { subject.process! }.not_to change { product.reload.variants.count }
      expect(product.default_variant.reload.weight).to eq(2.5)
    end
  end

  context 'when importing a variant row with options but product does not exist' do
    let(:row_data) do
      csv_row_hash(
        'slug' => 'non-existent-shirt',
        'sku' => 'NON-EXISTENT-SHIRT-BLUE-XS',
        'price' => '62.99',
        'currency' => 'USD',
        'option1_name' => 'Color',
        'option1_value' => 'Blue',
        'option2_name' => 'Size',
        'option2_value' => 'XS'
      )
    end

    it 'raises ActiveRecord::RecordNotFound' do
      expect { subject.process! }.to raise_error(ActiveRecord::RecordNotFound)
    end
  end

  # How a Spree export and a Shopify export both write a multi-variant product:
  # the product's own attributes sit on its first variant's row.
  context 'when importing a row carrying both product attributes and options' do
    let(:row_data) do
      csv_row_hash(
        'slug' => 'linen-shirt',
        'sku' => 'LINEN-SHIRT-BLUE',
        'name' => 'Linen Shirt',
        'status' => 'active',
        'description' => 'Breathable linen.',
        'price' => '62.99',
        'currency' => 'USD',
        'product_type' => 'Apparel',
        'option1_name' => 'Color',
        'option1_value' => 'Blue'
      )
    end

    it 'creates the product and the option variant from the one row' do
      variant = subject.process!
      product = variant.product

      expect(product.slug).to eq 'linen-shirt'
      expect(product.name).to eq 'Linen Shirt'
      expect(product.status).to eq 'active'
      expect(product.description).to eq 'Breathable linen.'
      expect(product.product_type.name).to eq 'Apparel'

      expect(variant.sku).to eq 'LINEN-SHIRT-BLUE'
      expect(variant.option_values.map(&:label)).to eq ['Blue']
      expect(variant.price_in('USD').amount.to_f).to eq 62.99
    end

    it 'leaves no option-less placeholder variant behind' do
      product = subject.process!.product

      expect(product.variants.reload.count).to eq 1
      expect(product.default_variant.option_values.map(&:label)).to eq ['Blue']
    end

    context 'when the product already exists' do
      let!(:existing_product) { create(:product, slug: 'linen-shirt', name: 'Old Name', status: 'draft') }

      it 'updates the product-level fields' do
        product = subject.process!.product

        expect(product.id).to eq existing_product.id
        expect(product.name).to eq 'Linen Shirt'
        expect(product.status).to eq 'active'
      end
    end

    context 'followed by the product\'s remaining variant rows' do
      let(:second_row) do
        create(:import_row, import: import, data: csv_row_hash(
          'slug' => 'linen-shirt',
          'sku' => 'LINEN-SHIRT-RED',
          'price' => '62.99',
          'currency' => 'USD',
          'option1_name' => 'Color',
          'option1_value' => 'Red'
        ).to_json)
      end

      it 'keeps every variant' do
        product = subject.process!.product
        described_class.new(second_row).process!

        expect(product.variants.reload.flat_map { |v| v.option_values.map(&:label) }).to contain_exactly('Blue', 'Red')
      end
    end
  end

  context 'when importing a variant row with options but slug is missing' do
    let(:row_data) do
      csv_row_hash(
        'slug' => '',
        'sku' => 'MISSING-SLUG-BLUE-XS',
        'price' => '62.99',
        'currency' => 'USD',
        'option1_name' => 'Color',
        'option1_value' => 'Blue',
        'option2_name' => 'Size',
        'option2_value' => 'XS'
      )
    end

    it 'raises ActiveRecord::RecordNotFound with descriptive message' do
      expect { subject.process! }.to raise_error(ActiveRecord::RecordNotFound, 'Product slug is required for variant rows')
    end
  end

  context 'when variant row refers to missing product slug' do
    let(:row_data) do
      csv_row_hash(
        'slug' => 'new-missing-shirt',
        'sku' => 'NEW-MISSING-SHIRT-SKU',
        'name' => 'Brand New Shirt',
        'status' => 'active',
        'price' => '99.99',
        'currency' => 'USD'
      )
    end

    it 'creates a new product and assigns the SKU to its default variant if no option1_name given' do
      product = subject.process!

      expect(product).to be_persisted
      expect(product.slug).to eq 'new-missing-shirt'
      expect(product.default_variant.sku).to eq 'NEW-MISSING-SHIRT-SKU'
    end
  end

  context 'with custom_fields' do
    let!(:brand_custom_field_definition) do
      create(:custom_field_definition,
             namespace: 'custom',
             key: 'brand',
             label: 'Brand',
             resource_type: 'Spree::Product',
             field_type: 'Spree::CustomFields::ShortText')
    end

    let!(:material_custom_field_definition) do
      create(:custom_field_definition,
             namespace: 'custom',
             key: 'material',
             label: 'Material',
             resource_type: 'Spree::Product',
             field_type: 'Spree::CustomFields::ShortText')
    end

    let(:row_data) do
      base_data = csv_row_hash(
        'slug' => 'denim-shirt',
        'name' => 'Denim Shirt',
        'status' => 'active',
        'price' => '62.99',
        'currency' => 'USD'
      )
      # Add custom_field keys directly to the hash
      base_data.merge(
        'custom_field.custom.brand' => 'Awesome Brand',
        'custom_field.custom.material' => 'Cotton'
      )
    end

    # Override the top-level before to create mappings after custom_field definitions exist
    before do
      Spree.import_start_mapping_workflow.call(import: import)
    end

    let(:product) { subject.process! }

    it 'creates mappings for custom_fields automatically' do
      expect(import.mappings.where(schema_field: 'custom_field.custom.brand').exists?).to be true
      expect(import.mappings.where(schema_field: 'custom_field.custom.material').exists?).to be true
    end

    it 'auto-assigns file_column for custom_field mappings when CSV headers match' do
      # Verify CSV headers include custom_field keys
      expect(import.csv_headers).to include('custom_field.custom.brand', 'custom_field.custom.material')

      brand_mapping = import.mappings.find_by(schema_field: 'custom_field.custom.brand')
      material_mapping = import.mappings.find_by(schema_field: 'custom_field.custom.material')

      expect(brand_mapping.file_column).to eq('custom_field.custom.brand')
      expect(material_mapping.file_column).to eq('custom_field.custom.material')
      expect(brand_mapping.mapped?).to be true
      expect(material_mapping.mapped?).to be true
    end

    it 'sets custom_fields on the product' do
      expect(product).to be_persisted
      expect(product.has_custom_field?('custom.brand')).to be true
      expect(product.has_custom_field?('custom.material')).to be true
      expect(product.get_custom_field('custom.brand').value).to eq 'Awesome Brand'
      expect(product.get_custom_field('custom.material').value).to eq 'Cotton'
    end

    context 'when updating an existing product with custom_fields' do
      let!(:existing_product) do
        p = create(:product, slug: 'denim-shirt', name: 'Denim Shirt')
        p.set_custom_field('custom.brand', 'Old Brand')
        p.set_custom_field('custom.material', 'Old Material')
        p
      end

      it 'updates existing custom_fields' do
        expect(product.id).to eq existing_product.id
        expect(product.get_custom_field('custom.brand').value).to eq 'Awesome Brand'
        expect(product.get_custom_field('custom.material').value).to eq 'Cotton'
      end
    end

    context 'when custom_field value is blank' do
      let(:row_data) do
        base_data = csv_row_hash(
          'slug' => 'denim-shirt',
          'name' => 'Denim Shirt',
          'status' => 'active',
          'price' => '62.99',
          'currency' => 'USD'
        )
        base_data.merge(
          'custom_field.custom.brand' => 'Awesome Brand',
          'custom_field.custom.material' => ''
        )
      end

      it 'skips blank custom_field values' do
        expect(product.has_custom_field?('custom.brand')).to be true
        expect(product.get_custom_field('custom.brand').value).to eq 'Awesome Brand'
        expect(product.has_custom_field?('custom.material')).to be false
      end
    end

    context 'when updating existing product custom_fields with blank values' do
      let!(:existing_product) do
        p = create(:product, slug: 'denim-shirt', name: 'Denim Shirt')
        p.set_custom_field('custom.brand', 'Old Brand')
        p.set_custom_field('custom.material', 'Old Material')
        p
      end

      let(:row_data) do
        base_data = csv_row_hash(
          'slug' => 'denim-shirt',
          'name' => 'Denim Shirt',
          'status' => 'active',
          'price' => '62.99',
          'currency' => 'USD'
        )
        base_data.merge(
          'custom_field.custom.brand' => 'New Brand',
          'custom_field.custom.material' => ''
        )
      end

      it 'removes existing custom_field when empty value is uploaded' do
        expect(existing_product.custom_fields.count).to eq 2

        expect(product.id).to eq existing_product.id
        expect(product.has_custom_field?('custom.brand')).to be true
        expect(product.get_custom_field('custom.brand').value).to eq 'New Brand'
        expect(product.has_custom_field?('custom.material')).to be false
        expect(product.custom_fields.count).to eq 1
      end

      context 'when all custom_fields have blank values' do
        let(:row_data) do
          base_data = csv_row_hash(
            'slug' => 'denim-shirt',
            'name' => 'Denim Shirt',
            'status' => 'active',
            'price' => '62.99',
            'currency' => 'USD'
          )
          base_data.merge(
            'custom_field.custom.brand' => '',
            'custom_field.custom.material' => ''
          )
        end

        it 'removes all existing custom_fields' do
          expect(existing_product.custom_fields.count).to eq 2

          expect(product.id).to eq existing_product.id
          expect(product.has_custom_field?('custom.brand')).to be false
          expect(product.has_custom_field?('custom.material')).to be false
          expect(product.custom_fields.count).to eq 0
        end
      end
    end

    context 'when processing a variant row' do
      let!(:existing_product) do
        p = create(:product, slug: 'denim-shirt', name: 'Denim Shirt')
        p.set_custom_field('custom.brand', 'Awesome Brand')
        p.set_custom_field('custom.material', 'Cotton')
        p
      end

      let(:row_data) do
        csv_row_hash(
          'slug' => 'denim-shirt',
          'sku' => 'DENIM-SHIRT-BLUE-XS',
          'price' => '62.99',
          'currency' => 'USD',
          'option1_name' => 'Color',
          'option1_value' => 'Blue',
          'option2_name' => 'Size',
          'option2_value' => 'XS',
          'custom_field.custom.brand' => '',
          'custom_field.custom.material' => ''
        )
      end

      it 'does not clear out existing custom_field values' do
        expect(existing_product.custom_fields.count).to eq 2

        product = variant.product

        expect(product.id).to eq existing_product.id
        expect(product.has_custom_field?('custom.brand')).to be true
        expect(product.get_custom_field('custom.brand').value).to eq 'Awesome Brand'
        expect(product.has_custom_field?('custom.material')).to be true
        expect(product.get_custom_field('custom.material').value).to eq 'Cotton'
        expect(product.custom_fields.count).to eq 2
      end
    end
  end

  context 'when importing with product_type' do
    let(:product) { subject.process! }

    context 'when the product type exists' do
      let!(:digital_profile) { create(:digital_delivery_profile, store: store) }
      let!(:digital_type) { create(:product_type, name: 'Digital', store: store, delivery_profile: digital_profile) }

      let(:row_data) do
        csv_row_hash(
          'slug' => 'digital-product',
          'name' => 'Digital Product',
          'status' => 'active',
          'price' => '29.99',
          'currency' => 'USD',
          'product_type' => 'Digital'
        )
      end

      it 'assigns it and stamps its template delivery profile' do
        expect(product.product_type).to eq digital_type
        expect(product.delivery_profile).to eq digital_profile
      end
    end

    context 'when the product type does not exist' do
      let(:row_data) do
        csv_row_hash(
          'slug' => 'new-type-product',
          'name' => 'New Type Product',
          'status' => 'active',
          'price' => '29.99',
          'currency' => 'USD',
          'product_type' => 'Apparel'
        )
      end

      it 'creates it in the store, defaulting to the store default profile' do
        expect(product.product_type.name).to eq 'Apparel'
        expect(product.product_type.store).to eq store
        expect(product.delivery_profile).to eq store.default_delivery_profile
      end
    end

    context 'when updating a product with a different product_type' do
      let!(:apparel_type) { create(:product_type, name: 'Apparel', store: store) }
      let!(:digital_type) { create(:product_type, name: 'Digital', store: store) }
      let!(:existing_product) do
        create(:product, slug: 'product-to-update', name: 'Product', store: store, product_type: apparel_type)
      end

      let(:row_data) do
        csv_row_hash(
          'slug' => 'product-to-update',
          'name' => 'Product',
          'status' => 'active',
          'price' => '29.99',
          'currency' => 'USD',
          'product_type' => 'Digital'
        )
      end

      it 'updates the product type' do
        expect(product.id).to eq existing_product.id
        expect(product.product_type).to eq digital_type
      end
    end

    context 'when product_type is not provided' do
      let(:row_data) do
        csv_row_hash(
          'slug' => 'product-no-type',
          'name' => 'Product',
          'status' => 'active',
          'price' => '29.99',
          'currency' => 'USD'
        )
      end

      it 'leaves it unset and rides the store default profile' do
        expect(product.product_type).to be_nil
        expect(product.delivery_profile).to eq store.default_delivery_profile
      end
    end
  end

  context 'when importing with tax_category' do
    let(:product) { subject.process! }

    context 'when tax_category exists' do
      let!(:clothing_tax) { create(:tax_category, name: 'Clothing') }

      let(:row_data) do
        csv_row_hash(
          'slug' => 'test-product',
          'name' => 'Test Product',
          'status' => 'active',
          'price' => '29.99',
          'currency' => 'USD',
          'tax_category' => 'Clothing'
        )
      end

      it 'assigns the tax category to the default variant' do
        expect(product.default_variant.tax_category).to eq clothing_tax
      end
    end

    context 'when tax_category does not exist' do
      let(:row_data) do
        csv_row_hash(
          'slug' => 'test-product',
          'name' => 'Test Product',
          'status' => 'active',
          'price' => '29.99',
          'currency' => 'USD',
          'tax_category' => 'NonExistent'
        )
      end

      it 'does not assign a tax category' do
        expect(product.default_variant.tax_category).to be_nil
      end
    end

    context 'when the named tax category belongs to another store' do
      let!(:foreign_tax) { create(:tax_category, name: 'Clothing', store: create(:store)) }

      let(:row_data) do
        csv_row_hash(
          'slug' => 'test-product',
          'name' => 'Test Product',
          'status' => 'active',
          'price' => '29.99',
          'currency' => 'USD',
          'tax_category' => 'Clothing'
        )
      end

      it 'does not reach across stores' do
        expect(product.default_variant.tax_category).to be_nil
      end
    end

    context 'when updating variant with different tax_category' do
      let!(:standard_tax) { create(:tax_category, name: 'Standard') }
      let!(:clothing_tax) { create(:tax_category, name: 'Clothing') }
      let!(:existing_product) do
        p = create(:product, slug: 'product-to-update', name: 'Product')
        p.default_variant.update(tax_category: standard_tax)
        p
      end

      let(:row_data) do
        csv_row_hash(
          'slug' => 'product-to-update',
          'name' => 'Product',
          'status' => 'active',
          'price' => '29.99',
          'currency' => 'USD',
          'tax_category' => 'Clothing'
        )
      end

      it 'updates the tax category' do
        expect(product.id).to eq existing_product.id
        expect(product.default_variant.tax_category).to eq clothing_tax
      end
    end

    context 'when tax_category is not provided' do
      let(:row_data) do
        csv_row_hash(
          'slug' => 'product-no-tax',
          'name' => 'Product',
          'status' => 'active',
          'price' => '29.99',
          'currency' => 'USD'
        )
      end

      it 'does not assign a tax category' do
        expect(product.default_variant.tax_category).to be_nil
      end
    end

    context 'when importing an option variant with tax_category' do
      let!(:clothing_tax) { create(:tax_category, name: 'Clothing') }
      let!(:product) do
        p = create(:product, slug: 'denim-shirt', name: 'Denim Shirt')
        color = create(:option_type, name: 'color', label: 'Color')
        p.option_types << color
        p
      end

      let(:row_data) do
        csv_row_hash(
          'slug' => 'denim-shirt',
          'sku' => 'DENIM-SHIRT-BLUE',
          'price' => '62.99',
          'currency' => 'USD',
          'tax_category' => 'Clothing',
          'option1_name' => 'Color',
          'option1_value' => 'Blue'
        )
      end

      it 'assigns the tax category to the option variant' do
        expect(variant.option_values.map(&:label)).to contain_exactly('Blue')
        expect(variant.tax_category).to eq clothing_tax
      end
    end
  end
end
