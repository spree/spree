require 'spec_helper'

RSpec.describe Spree::Imports::RowProcessors::ProductVariant, type: :service do
  use_record_fixtures

  include ActiveJob::TestHelper

  subject { described_class.new(row) }

  let(:store) { Spree::Store.default }
  let(:import) { Spree::Imports::Products.create!(store: store, user: spree_admin_users(:admin), attachment: attachable_fixture('files/products_import.csv')) }
  let(:row) { Spree::ImportRow.create!(import: import, row_number: 1, data: row_data.to_json) }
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
    let!(:carton) { Spree::PackageType.create!(store: store, kind: 'carton', name: 'Large carton') }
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
      let!(:carton) { Spree::PackageType.create!(store: spree_stores(:other), kind: 'carton', name: 'Large carton') }

      it 'leaves the variant unpacked rather than reaching across stores' do
        expect(product.default_variant.carton_package_type).to be_nil
      end
    end

    # A seller's spreadsheet names their own cartons and the marketplace's
    # shared ones, never another seller's
    # (docs/plans/6.0-seller-package-types.md).
    context 'when a seller imports' do
      let(:seller) { spree_sellers(:newcomer) }
      let(:import) { Spree::Imports::Products.create!(store: store, seller: seller, user: spree_admin_users(:admin), attachment: attachable_fixture('files/products_import.csv')) }

      it 'packs into the marketplace’s carton when the seller has none of that name' do
        expect(product.default_variant.carton_package_type).to eq(carton)
      end

      it 'prefers the seller’s own carton over a marketplace carton of the same name' do
        sellers_own = Spree::PackageType.create!(store: store, seller: seller, kind: 'carton', name: 'Large carton')

        expect(product.default_variant.carton_package_type).to eq(sellers_own)
      end

      it 'leaves the variant unpacked rather than reaching for another seller’s carton' do
        carton.update!(seller: spree_sellers(:other_newcomer))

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
      # So that the only level is the one the row makes.
      spree_stock_locations(:warehouse).update!(default: true, propagate_all_variants: false)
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
      let!(:existing_product) { spree_products(:shirt).tap { |product| product.update!(slug: 'denim-shirt', name: 'Old Name') } }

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
    end

    # Slugs are unique across the installation, so the row cannot claim it —
    # but it must never resolve onto the other store's product either.
    context "when another store's product has that slug" do
      let!(:foreign_product) do
        create_product(sku: 'PRODUCT-1', slug: 'denim-shirt', name: 'Old Name', store: spree_stores(:other))
      end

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
      p = spree_products(:shirt).tap { |product| product.update!(slug: 'denim-shirt', name: 'Denim Shirt') }
      # Add Color and Size option types
      color = Spree::OptionType.create!(name: 'color', label: 'Color')
      size = Spree::OptionType.create!(name: 'size', label: 'Size')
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
      let!(:black_and_red) { Spree::OptionValue.create!(name: 'black-and-red', label: 'Black and Red', option_type: color) }
      let!(:red) { Spree::OptionValue.create!(name: 'red', label: 'Red', option_type: color) }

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
      let!(:color_family) { Spree::OptionType.create!(name: 'color-family', label: 'Color Family', store: store) }

      it 'picks the exactly matching option type' do
        expect(variant.option_values.map(&:option_type)).not_to include(color_family)
        expect(variant.option_values.map { |ov| ov.option_type.label }).to include('Color')
      end
    end

    context 'when another store has an option type with the same name' do
      let!(:foreign_fabric) { Spree::OptionType.create!(name: 'fabric', label: 'Fabric', store: spree_stores(:other)) }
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
        let!(:color_blue) do
          Spree::OptionValue.create!(
            name: 'Blue',
            label: 'Blue',
            option_type: Spree::OptionType.find_by(name: 'color')
          )
        end
        let!(:size_xs) do
          Spree::OptionValue.create!(
            name: 'XS',
            label: 'XS',
            option_type: Spree::OptionType.find_by(name: 'size')
          )
        end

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
      let(:color_option_type) do
        Spree::OptionType.find_by(name: 'color') || Spree::OptionType.create!(
          name: 'color',
          label: 'Color'
        )
      end
      let(:size_option_type) { Spree::OptionType.find_by(name: 'size') || Spree::OptionType.create!(name: 'size', label: 'Size') }
      let(:blue_option_value) { Spree::OptionValue.create!(name: 'Blue', label: 'Blue', option_type: color_option_type) }
      let(:xs_option_value) { Spree::OptionValue.create!(name: 'XS', label: 'XS', option_type: size_option_type) }
      let!(:variant) do
        create_variant(
          product: product,
          sku: 'DENIM-SHIRT-XS-BLUE',
          prices: [{ currency: 'USD', amount: 50.99 }],
          option_values: [blue_option_value, xs_option_value]
        )
      end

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
        other_row = Spree::ImportRow.create!(import: import, row_number: 2, data: other_data.to_json)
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
    let(:color_option_type) { Spree::OptionType.create!(name: 'color', label: 'Color') }
    let(:blue_option_value) { Spree::OptionValue.create!(name: 'Blue', label: 'Blue', option_type: color_option_type) }

    let!(:product) do
      p = spree_products(:shirt).tap { |product| product.update!(slug: 'denim-shirt', name: 'Denim Shirt') }
      p.option_types << color_option_type
      p
    end

    let!(:existing_variant) do
      create_variant(
        product: product,
        sku: 'DENIM-SHIRT-BLUE',
        prices: [{ currency: 'USD', amount: 62.99 }],
        option_values: [blue_option_value]
      )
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
      clothing_category = Spree::Category.create!(name: 'Clothing')
      product.update!(categories: [clothing_category])

      subject.process!
      expect(product.reload.categories).to eq [clothing_category]
    end

    it 'preserves product custom_fields' do
      create_custom_field_definition(key: 'brand', label: 'Brand')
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
    let!(:product) { spree_products(:mug).tap { |product| product.update!(name: 'Mug') } }
    let!(:existing_variant) { product.default_variant.tap { |variant| variant.update!(sku: 'MUG', track_inventory: true) } }
    let!(:warehouse) { create_stock_location(store: store, name: 'Warehouse B') }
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
      let(:seller) { Spree::Seller.create!(name: 'Seller 1', store: store) }
      let!(:warehouse) { create_stock_location(store: store, seller: seller, name: 'Warehouse B') }

      it "does not reach it for a marketplace product" do
        expect { subject.process! }.to raise_error(ArgumentError, 'You have no stock location named warehouse b.')
      end

      context "and the product is that seller's" do
        # Created first, so only the ordering keeps it from winning the lookup.
        let!(:marketplace_namesake) { create_stock_location(store: store, name: 'Warehouse B') }
        let!(:warehouse) do
          marketplace_namesake
          create_stock_location(store: store, seller: seller, name: 'Warehouse B')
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
      spree_products(:shirt).tap { |product| product.update!(slug: 'denim-shirt', name: 'Denim Shirt') }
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
      spree_products(:shirt).tap { |product| product.update!(slug: 'denim-shirt', name: 'Denim Shirt') }
    end

    let(:row_data) do
      csv_row_hash(
        'slug' => 'denim-shirt',
        'image1_src' => 'https://example.com/image1.jpg',
        'image2_src' => 'https://example.com/image2.jpg',
        'image3_src' => 'https://example.com/image3.jpg'
      )
    end

    it 'enqueues SaveFromUrlJob attached to the product (no variant link)' do
      expect { subject.process! }
        .to have_enqueued_job(Spree::Images::SaveFromUrlJob).exactly(3).times.on_queue(Spree.queues.images)
        .and have_enqueued_job(Spree::Images::SaveFromUrlJob).with(product.id, 'Spree::Product', row_data['image1_src'], nil, nil, nil)
        .and have_enqueued_job(Spree::Images::SaveFromUrlJob).with(product.id, 'Spree::Product', row_data['image2_src'], nil, nil, nil)
        .and have_enqueued_job(Spree::Images::SaveFromUrlJob).with(product.id, 'Spree::Product', row_data['image3_src'], nil, nil, nil)
    end
  end

  context 'with images on a variant row' do
    let!(:product) do
      spree_products(:shirt).tap { |product| product.update!(slug: 'denim-shirt', name: 'Denim Shirt') }
    end
    let!(:option_type) { Spree::OptionType.create!(name: 'color', label: 'Color') }
    let!(:option_value) { Spree::OptionValue.create!(name: 'blue', label: 'Blue', option_type: option_type) }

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

    it 'enqueues SaveFromUrlJob attached to the product, linking the variant' do
      result = nil
      expect { result = subject.process! }
        .to have_enqueued_job(Spree::Images::SaveFromUrlJob).exactly(1).times

      created_variant = result
      expect(created_variant.option_values.map(&:label)).to contain_exactly('Blue')
      expect(Spree::Images::SaveFromUrlJob).to have_been_enqueued
        .with(product.id, 'Spree::Product', row_data['image1_src'], nil, nil, created_variant.id)
    end
  end

  context 'with channels' do
    let!(:product) { spree_products(:shirt).tap { |product| product.update!(slug: 'denim-shirt', name: 'Denim Shirt') } }
    let!(:wholesale) { Spree::Channel.create!(store: store, name: 'Wholesale', code: 'wholesale') }
    let!(:pos) { Spree::Channel.create!(store: store, name: 'Point of Sale', code: 'pos') }

    let(:row_data) { csv_row_hash('slug' => 'denim-shirt', 'name' => 'Denim Shirt', 'channels' => 'wholesale, pos') }

    before { import.mappings.find_by(schema_field: 'channels').update!(file_column: 'channels') }

    it 'publishes the product on exactly the channels named, by code or name' do
      subject.process!

      expect(product.reload.channels).to contain_exactly(wholesale, pos)
    end

    context 'when a channel is named rather than coded' do
      let(:row_data) { csv_row_hash('slug' => 'denim-shirt', 'name' => 'Denim Shirt', 'channels' => 'online store') }

      it 'finds it by name, whatever the case' do
        subject.process!

        expect(product.reload.channels).to contain_exactly(store.default_channel)
      end
    end

    context 'when the cell is blank' do
      let(:row_data) { csv_row_hash('slug' => 'denim-shirt', 'name' => 'Denim Shirt', 'channels' => '') }

      it 'takes the product off every channel' do
        subject.process!

        expect(product.reload.channels).to be_empty
      end
    end

    context 'when a channel does not exist' do
      let(:row_data) { csv_row_hash('slug' => 'denim-shirt', 'name' => 'Renamed', 'channels' => 'marketplace') }

      it 'fails the row with nothing written' do
        expect { described_class.new(row) }.to raise_error(ArgumentError, 'You have no sales channel named marketplace.')
        expect(product.reload).to have_attributes(name: 'Denim Shirt', channels: [store.default_channel])
      end
    end

    context 'when the file has no channels column' do
      before { import.mappings.where(schema_field: 'channels').update_all(file_column: nil) }

      it 'leaves the channels alone' do
        subject.process!

        expect(product.reload.channels).to contain_exactly(store.default_channel)
      end
    end
  end

  context 'with taxons' do
    let!(:product) { spree_products(:shirt).tap { |product| product.update!(slug: 'denim-shirt', name: 'Denim Shirt') } }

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
      let!(:category) { Spree::Category.create!(name: 'Category 2', store: store) }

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
      spree_products(:shirt).tap { |product| product.update!(slug: 'denim-shirt', name: 'Denim Shirt', sku: 'DENIM-SHIRT-PLAIN') }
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
    let!(:product) { spree_products(:shirt).tap { |product| product.update!(slug: 'plain-tee', name: 'Plain Tee') } }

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
      let!(:existing_product) { spree_products(:shirt).tap { |product| product.update!(slug: 'linen-shirt', name: 'Old Name', status: 'draft') } }

      it 'updates the product-level fields' do
        product = subject.process!.product

        expect(product.id).to eq existing_product.id
        expect(product.name).to eq 'Linen Shirt'
        expect(product.status).to eq 'active'
      end
    end

    context 'followed by the product\'s remaining variant rows' do
      let(:second_row) do
        Spree::ImportRow.create!(import: import, row_number: 2, data: csv_row_hash(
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
    let!(:brand_custom_field_definition) { create_custom_field_definition(key: 'brand', label: 'Brand') }

    let!(:material_custom_field_definition) { create_custom_field_definition(key: 'material', label: 'Material') }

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
        p = spree_products(:shirt).tap { |product| product.update!(slug: 'denim-shirt', name: 'Denim Shirt') }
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
        p = spree_products(:shirt).tap { |product| product.update!(slug: 'denim-shirt', name: 'Denim Shirt') }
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
        p = spree_products(:shirt).tap { |product| product.update!(slug: 'denim-shirt', name: 'Denim Shirt') }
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
      let!(:digital_profile) { Spree::DeliveryProfiles::Digital.create!(name: 'Digital 1', store: store) }
      let!(:digital_type) { Spree::ProductType.create!(name: 'Digital', store: store, delivery_profile: digital_profile) }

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
      let!(:apparel_type) { Spree::ProductType.create!(name: 'Apparel', store: store) }
      let!(:digital_type) { Spree::ProductType.create!(name: 'Digital', store: store) }
      let!(:existing_product) do
        spree_products(:shirt).tap { |record| record.update!(slug: 'product-to-update', name: 'Product', product_type: apparel_type) }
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
      let!(:clothing_tax) { Spree::TaxCategory.create!(name: 'Clothing') }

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
      let!(:foreign_tax) { Spree::TaxCategory.create!(name: 'Clothing', store: spree_stores(:other)) }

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
      let!(:standard_tax) { spree_tax_categories(:standard) }
      let!(:clothing_tax) { Spree::TaxCategory.create!(name: 'Clothing') }
      let!(:existing_product) do
        spree_products(:shirt).tap do |product|
          product.update!(slug: 'product-to-update', name: 'Product')
          product.default_variant.update!(tax_category: standard_tax)
        end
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
      let!(:clothing_tax) { Spree::TaxCategory.create!(name: 'Clothing') }
      let!(:product) do
        p = spree_products(:shirt).tap { |product| product.update!(slug: 'denim-shirt', name: 'Denim Shirt') }
        color = Spree::OptionType.create!(name: 'color', label: 'Color')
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

  context "when a seller's import sets stock" do
    let(:seller) { spree_sellers(:northwind) }
    let!(:stock_location) { create_stock_location(name: 'Northwind shelf', store: store, seller: seller) }
    let(:user) { Spree.admin_user_class.create!(email: 'importer@example.com', password: 'secret123') }
    let(:import) do
      Spree::Imports::Products.create!(
        store: store, seller: seller, user: user, attachment: attachable_fixture('files/products_import.csv')
      )
    end
    let(:row_data) { csv_row_hash('slug' => 'seller-lamp', 'name' => 'Seller Lamp', 'price' => '10.00', 'inventory_count' => '5') }

    def member_with(*permissions)
      seller.add_user(user, Spree::Role.create!(name: 'Member', resource: seller, permissions: permissions))
    end

    it 'fails the row, writing nothing, when its creator lacks write_stock' do
      member_with('write_products')

      expect { subject.process! }.to raise_error(ArgumentError, 'Setting stock needs the write_stock permission, which the person who started this import does not hold.')
      expect(seller.products.find_by(slug: 'seller-lamp')).to be_nil
    end

    context 'when the row only switches inventory tracking' do
      let(:row_data) { csv_row_hash('slug' => 'seller-lamp', 'name' => 'Seller Lamp', 'price' => '10.00', 'track_inventory' => 'false') }

      it 'fails the row when its creator lacks write_stock' do
        member_with('write_products')

        expect { subject.process! }.to raise_error(ArgumentError, 'Setting stock needs the write_stock permission, which the person who started this import does not hold.')
      end
    end

    it 'sets the stock when its creator holds write_stock' do
      member_with('write_products', 'write_stock')

      expect(subject.process!.total_on_hand).to eq(5)
    end
  end
end
