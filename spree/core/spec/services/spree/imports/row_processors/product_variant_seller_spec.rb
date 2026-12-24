require 'spec_helper'

# A seller's CSV import runs the operator's pipeline, narrowed twice: it may
# only resolve onto that seller's own products, and what it creates is theirs
# and lands as a draft. Both narrowings live in the row processor rather than
# in a controller, because rows are processed in a background job long after
# any request scope is gone.
RSpec.describe Spree::Imports::RowProcessors::ProductVariant, 'for a seller-owned import', type: :service do
  use_record_fixtures

  subject { described_class.new(row) }

  let(:store) { Spree::Store.default }
  let(:seller) { spree_sellers(:newcomer) }
  let(:other_seller) { spree_sellers(:other_newcomer) }

  # A real seller's staff member: their role is held on the seller, never on
  # the store. The other examples' user is a store admin, whose blanket
  # access would hide whether the scoping below actually works.
  let(:seller_role) { Spree::Role.create!(name: 'Seller', resource: seller, permissions: %w[write_products]) }
  let(:seller_user) do
    Spree.admin_user_class.create!(email: 'staff@example.com', password: 'secret123').
      tap { |user| seller.add_user(user, seller_role) }
  end
  let(:import) { Spree::Imports::Products.create!(store: store, seller: seller, user: seller_user, attachment: attachable_fixture('files/products_import.csv')) }
  let(:row) { Spree::ImportRow.create!(import: import, row_number: 1, data: row_data.to_json) }
  let(:csv_row_headers) { Spree::ImportSchemas::Products.new.headers }

  before do
    Spree.import_start_mapping_workflow.call(import: import)
    # `product_type` is not auto-assigned (its CSV header differs from the
    # schema field), so map it by hand as the existing processor spec does.
    import.mappings.find_by(schema_field: 'product_type')&.update(file_column: 'product_type')
  end

  def csv_row_hash(attrs = {})
    csv_row_headers.index_with { |header| attrs[header] }
  end

  describe 'ownership' do
    let(:row_data) do
      csv_row_hash('slug' => 'denim-shirt', 'name' => 'Denim Shirt', 'price' => '62.99')
    end

    it 'stamps the seller on a product it creates' do
      product = subject.process!

      expect(product.seller).to eq(seller)
      expect(product.store).to eq(store)
    end
  end

  describe 'the status column' do
    let(:row_data) do
      csv_row_hash('slug' => 'denim-shirt', 'name' => 'Denim Shirt', 'price' => '62.99',
                   'status' => 'active')
    end

    # A seller reaches `active` only through review, so the column is ignored
    # rather than honoured — otherwise a CSV would publish to the marketplace
    # catalog with nobody having looked at it.
    it 'never lets a seller publish by uploading' do
      expect(subject.process!.status).to eq('draft')
    end

    context 'when the import is the operator\'s own' do
      let(:import) { Spree::Imports::Products.create!(store: store, user: spree_admin_users(:admin), attachment: attachable_fixture('files/products_import.csv')) }

      it 'still honours the column' do
        expect(subject.process!.status).to eq('active')
      end
    end
  end

  describe 'reach' do
    let!(:theirs) do
      spree_products(:shirt).tap { |product| product.update!(slug: 'denim-shirt', name: 'Their Shirt', seller: other_seller) }
    end

    let(:row_data) do
      csv_row_hash('slug' => 'denim-shirt', 'name' => 'Renamed By Me', 'price' => '1.00')
    end

    # The ability cannot answer this: it grants capability, never tenancy, so
    # `write_products` reaches every product in the class. Without the scope
    # narrowing, this row would resolve onto the other seller's product and
    # rename it.
    #
    # The row fails rather than creating a second product, because a slug is
    # unique per store — which is the right answer either way: the seller sees
    # a failed row naming the slug, and nobody else's listing moved.
    it "never touches another seller's product with a matching slug" do
      expect { subject.process! rescue nil }.not_to(change { theirs.reload.name })
    end

    it 'fails the row rather than editing across sellers' do
      expect { subject.process! }.to raise_error(ActiveRecord::RecordInvalid, /Slug/)
    end
  end

  # Ownership is what makes this work: SKU uniqueness is scoped to the
  # variant's resolved seller, so the seller must be on the product before its
  # variants are saved. Two sellers listing the same manufacturer part number
  # is ordinary on a marketplace.
  describe 'a SKU another seller already uses' do
    let!(:theirs) do
      spree_products(:shirt).tap { |product| product.update!(slug: 'their-lamp', seller: other_seller) }.tap do |product|
        product.default_variant.update!(sku: 'LAMP-1')
      end
    end

    let(:row_data) do
      csv_row_hash('slug' => 'my-lamp', 'sku' => 'LAMP-1', 'name' => 'My Lamp', 'price' => '1.00')
    end

    it 'imports without colliding' do
      variant = subject.process!

      expect(variant).to be_persisted
      expect(subject.product.seller).to eq(seller)
    end
  end

  # Filing and vocabulary are the marketplace's, not a seller's — the same
  # line the seller products endpoint draws by refusing these attributes.
  describe 'the marketplace\'s own vocabulary' do
    let(:row_data) do
      csv_row_hash('slug' => 'denim-shirt', 'name' => 'Denim Shirt', 'price' => '1.00',
                   'tags' => 'ECO, Gold', 'category1' => 'Invented Category',
                   'product_type' => 'Invented Type')
    end

    it 'creates no product type a seller could not have chosen' do
      expect { subject.process! }.not_to change(Spree::ProductType, :count)
    end

    it 'writes no tags into the store\'s vocabulary' do
      expect { subject.process! }.not_to have_enqueued_job(Spree::Imports::AssignTagsJob)
    end

    it 'files the product into no category' do
      expect { subject.process! }.not_to have_enqueued_job(Spree::Imports::CreateCategoriesJob)
    end

    context 'when the import is the operator\'s own' do
      let(:import) { Spree::Imports::Products.create!(store: store, user: spree_admin_users(:admin), attachment: attachable_fixture('files/products_import.csv')) }

      it 'still creates the type it was given' do
        expect { subject.process! }.to change(Spree::ProductType, :count).by(1)
      end
    end
  end

  # The columns the seller products endpoint refuses are dropped too, on a
  # product the marketplace already approved as much as on a new one.
  describe 'what the seller API withholds' do
    let!(:mine) do
      spree_products(:shirt).tap do |product|
        product.update!(slug: 'denim-shirt', name: 'Denim Shirt', seller: seller, status: 'active')
      end
    end
    let!(:reduced) { Spree::TaxCategory.create!(store: store, name: 'Reduced') }
    let!(:definition) do
      Spree::CustomFieldDefinition.create!(
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        store: store,
        resource_type: 'Spree::Product',
        namespace: 'internal',
        key: 'margin'
      )
    end

    let(:row_data) do
      csv_row_hash('slug' => 'denim-shirt', 'name' => 'Denim Shirt', 'price' => '1.00',
                   'tax_category' => 'Reduced', 'image1_src' => 'https://example.com/a.jpg').
        merge('custom_field.internal.margin' => 'low')
    end

    before do
      Spree::ImportMapping.create!(
        import: import,
        schema_field: 'custom_field.internal.margin',
        file_column: 'custom_field.internal.margin'
      )
    end

    it 'leaves the tax category alone' do
      subject.process!

      expect(mine.reload.default_variant.tax_category).not_to eq(reduced)
    end

    it 'writes no custom fields' do
      subject.process!

      expect(mine.reload.custom_fields).to be_empty
    end

    it 'fetches no images' do
      expect { subject.process! }.not_to have_enqueued_job(Spree::Images::SaveFromUrlJob)
    end

    context 'when the import is the operator\'s own' do
      let(:import) { Spree::Imports::Products.create!(store: store, user: spree_admin_users(:admin), attachment: attachable_fixture('files/products_import.csv')) }

      it 'still writes them' do
        expect { subject.process! }.to have_enqueued_job(Spree::Images::SaveFromUrlJob)
        expect(mine.reload.default_variant.tax_category).to eq(reduced)
        expect(mine.custom_fields.sole.value).to eq('low')
      end
    end
  end

  # What a seller may add follows the store's `seller_option_additions`, so a
  # name the rule refuses fails the row with nothing written. The operator's
  # import creates them as it always has.
  describe 'option types and values' do
    let!(:product) { spree_products(:shirt).tap { |product| product.update!(slug: 'denim-shirt', name: 'Denim Shirt', seller: seller) } }
    let(:row_data) do
      csv_row_hash('slug' => 'denim-shirt', 'sku' => 'DENIM-GREEN', 'price' => '1.00',
                   'option1_name' => 'Finish', 'option1_value' => 'Green')
    end

    def vocabulary_and_variant_counts
      [Spree::OptionType.count, Spree::OptionValue.count, Spree::Variant.count]
    end

    it 'fails the row on an option type the marketplace does not offer, creating nothing' do
      before = vocabulary_and_variant_counts

      expect { described_class.new(row).process! }.
        to raise_error(ArgumentError, 'The marketplace has no option type named Finish, and it manages its option types.')
      expect(vocabulary_and_variant_counts).to eq(before)
    end

    it 'fails the row on a value the option type does not offer, creating nothing' do
      Spree::OptionType.create!(store: store, name: 'finish', label: 'Finish')
      before = vocabulary_and_variant_counts

      expect { described_class.new(row).process! }.
        to raise_error(ArgumentError, 'Finish has no value named Green, and the marketplace manages its option values.')
      expect(vocabulary_and_variant_counts).to eq(before)
    end

    it "builds the variant from the marketplace's option type and value" do
      finish = Spree::OptionType.create!(store: store, name: 'finish', label: 'Finish')
      green = Spree::OptionValue.create!(option_type: finish, name: 'green', label: 'Green')

      expect { subject.process! }.not_to change(Spree::OptionType, :count)
      expect(product.variants.find_by(sku: 'DENIM-GREEN').option_values).to eq([green])
    end

    context 'when the import is the operator\'s own' do
      let(:import) { Spree::Imports::Products.create!(store: store, user: spree_admin_users(:admin), attachment: attachable_fixture('files/products_import.csv')) }

      it 'still creates the option type and value it was given' do
        expect { subject.process! }.to change(Spree::OptionType, :count).by(1).
          and change(Spree::OptionValue, :count).by(1)
        expect(Spree::OptionValue.last.added_by_seller_id).to be_nil
      end
    end

    context 'when the store lets approved sellers add values' do
      let(:seller) { spree_sellers(:northwind) }
      let!(:finish) { Spree::OptionType.create!(store: store, name: 'finish', label: 'Finish') }

      before { allow_any_instance_of(Spree::Store).to receive(:preferred_seller_option_additions).and_return('values') }

      it 'adds the value, recording the seller' do
        expect { subject.process! }.to change(Spree::OptionValue, :count).by(1)

        green = finish.option_values.find_by!(name: 'green')
        expect(green.added_by_seller).to eq(seller)
        expect(product.variants.find_by(sku: 'DENIM-GREEN').option_values).to eq([green])
        expect(import.reload.added_option_values_count).to eq(1)
      end

      it 'refuses the value once the seller is suspended, though the import loaded them approved' do
        import.seller
        Spree::Seller.where(id: seller.id).update_all(status: 'suspended')

        expect { described_class.new(row) }.to raise_error(ArgumentError, /manages its option values/)
        expect(finish.option_values.reload).to be_empty
      end

      it 'still refuses an option type the marketplace lacks' do
        finish.destroy!

        expect { described_class.new(row).process! }.
          to raise_error(ArgumentError, /no option type named Finish/)
      end

      # The variant is saved with its new options in one transaction, so a
      # row refused at that point adds nothing to the shared list.
      it 'adds nothing when the variant is refused for a taken SKU' do
        Spree::Variant.create!(
          prices: [{ currency: 'USD', amount: 19.99 }],
          product: spree_products(:cap).tap { |product| product.update!(seller: seller) },
          sku: 'DENIM-GREEN'
        )

        expect { described_class.new(row).process! }.to raise_error(ActiveRecord::RecordInvalid, /SKU/i)
        expect(finish.option_values.reload).to be_empty
        # Given back, so the fixed row can be retried within the limit.
        expect(import.reload.added_option_values_count).to eq(0)
        expect(import.row_lookup_cache.keys.map(&:first)).not_to include(:option_value)
      end

      it 'gives the count back when the row fails before the product is written' do
        row.update!(data: csv_row_hash('slug' => 'denim-shirt', 'sku' => 'DENIM-GREEN', 'price' => '1.00', 'inventory_count' => '3',
                                       'stock_location' => 'Nowhere', 'option1_name' => 'Finish', 'option1_value' => 'Green').to_json)

        expect { described_class.new(row) }.to raise_error(ArgumentError)
        expect(import.reload.added_option_values_count).to eq(0)
      end

      it 'gives back what another import added after this row reserved it' do
        processor = described_class.new(row)
        Spree::OptionValue.create!(option_type: finish, name: 'green', label: 'Green')

        processor.process!
        expect(import.reload.added_option_values_count).to eq(0)
      end

      it 'keeps the count of a row that fails after its values were added' do
        allow_any_instance_of(Spree::Variant).to receive(:set_price).and_raise(ArgumentError, 'bad price')

        expect { described_class.new(row).process! }.to raise_error(ArgumentError, 'bad price')
        expect(finish.option_values.reload.map(&:name)).to eq(['green'])
        expect(import.reload.added_option_values_count).to eq(1)
      end

      it 'stops adding values once the import has added the most it may, before writing the product' do
        import.update_column(:added_option_values_count, described_class::MAX_ADDED_OPTION_VALUES)
        row.update!(data: csv_row_hash('slug' => 'linen-shirt', 'name' => 'Linen Shirt', 'sku' => 'LINEN-GREEN', 'price' => '1.00',
                                       'option1_name' => 'Finish', 'option1_value' => 'Green').to_json)

        expect { described_class.new(row).process! }.
          to raise_error(ArgumentError, /already added 100 new option values/)
        expect(finish.option_values.reload).to be_empty
        expect(Spree::Product.where(slug: 'linen-shirt')).not_to exist
      end

      it 'checks again before refusing a value its cached answer still counts as new' do
        Spree::OptionValue.create!(option_type: finish, name: 'green', label: 'Green')
        import.update_column(:added_option_values_count, described_class::MAX_ADDED_OPTION_VALUES)
        allow_any_instance_of(described_class).to receive(:cached_lookup).and_call_original
        allow_any_instance_of(described_class).to receive(:cached_lookup).
          with(:seller_option_refusals, anything).and_return({ refusals: [], added: 1 })

        expect { described_class.new(row).process! }.not_to raise_error
      end

      it 'does not count a value an earlier row added' do
        described_class.new(row).process!
        data = csv_row_hash('slug' => 'denim-shirt', 'sku' => 'DENIM-GREEN-2', 'price' => '1.00',
                            'option1_name' => 'Finish', 'option1_value' => 'Green')
        second = Spree::ImportRow.create!(import: import, row_number: 2, data: data.to_json)

        expect { described_class.new(second) }.not_to(change { import.reload.added_option_values_count })
      end

      it 'asks for a name in Latin letters' do
        row.update!(data: csv_row_hash('slug' => 'denim-shirt', 'sku' => 'DENIM-GREEN', 'price' => '1.00',
                                       'option1_name' => 'Finish', 'option1_value' => '緑').to_json)

        expect { described_class.new(row).process! }.to raise_error(ArgumentError, /needs a name in Latin letters/)
      end
    end

    context 'when the store lets approved sellers add types and values' do
      before { allow_any_instance_of(Spree::Store).to receive(:preferred_seller_option_additions).and_return('types_and_values') }

      it 'leaves a seller that is not approved adding nothing' do
        expect { described_class.new(row).process! }.to raise_error(ArgumentError, /no option type named Finish/)
      end

      context 'with an approved seller' do
        let(:seller) { spree_sellers(:northwind) }

        it 'adds the type out of the storefront filters, and its value' do
          subject.process!

          finish = Spree::OptionType.find_by!(store: store, name: 'finish')
          expect(finish).to have_attributes(added_by_seller_id: seller.id, filterable: false)
          expect(finish.option_values.sole).to have_attributes(name: 'green', added_by_seller_id: seller.id)
        end
      end
    end
  end

  describe 'inventory' do
    let!(:seller_location) do
      Spree::StockLocation.create!(
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        seller: seller,
        store: store,
        name: "#{seller.name} warehouse",
        default: false
      )
    end

    let(:row_data) do
      csv_row_hash('slug' => 'denim-shirt', 'name' => 'Denim Shirt', 'price' => '1.00',
                   'inventory_count' => '7')
    end

    # `Variant#default_stock_location` answers the *store's*, so without an
    # explicit location a seller's goods land in the marketplace's warehouse.
    it 'stocks the seller\'s own warehouse' do
      variant = subject.process!
      level = variant.stock_levels.find_by(stock_location: seller_location)

      expect(level).to be_present
      expect(level.count_on_hand).to eq(7)
    end

    context 'when the seller has no active location' do
      before { seller_location.update!(active: false) }

      it "fails the row rather than stocking the marketplace's warehouse" do
        expect { described_class.new(row) }.
          to raise_error(ArgumentError, 'You have no active stock location to keep this stock in.')
        expect(Spree::Product.find_by(slug: 'denim-shirt')).to be_nil
      end
    end

    context 'when the row names a location' do
      let(:marketplace_namesake) do
        Spree::StockLocation.create!(
          country_code: 'US',
          state_code: 'NY',
          active: true,
          backorderable_default: true,
          propagate_all_variants: false,
          store: store,
          name: 'Shared name'
        )
      end
      # Created after its namesake, so an unscoped lookup would find the marketplace's first.
      let!(:seller_location) do
        marketplace_namesake
        Spree::StockLocation.create!(
          country_code: 'US',
          state_code: 'NY',
          active: true,
          backorderable_default: true,
          propagate_all_variants: false,
          seller: seller,
          store: store,
          name: 'Shared name',
          default: false
        )
      end

      let(:row_data) do
        csv_row_hash('slug' => 'denim-shirt', 'name' => 'Denim Shirt', 'price' => '1.00',
                     'inventory_count' => '7', 'stock_location' => seller_location.name)
      end

      before { import.mappings.find_by(schema_field: 'stock_location').update!(file_column: 'stock_location') }

      it 'refuses a location the seller has deactivated' do
        seller_location.update!(active: false)

        expect { described_class.new(row) }.
          to raise_error(ArgumentError, "You have no stock location named #{seller_location.name}.")
      end

      it "resolves it among the seller's own, never the marketplace's namesake" do
        variant = subject.process!

        expect(variant.stock_levels.find_by(stock_location: seller_location).count_on_hand).to eq(7)
        expect(variant.stock_levels.find_by(stock_location: marketplace_namesake)).to be_nil
      end
    end
  end

  describe 'updating' do
    let!(:mine) do
      spree_products(:shirt).tap { |product| product.update!(slug: 'denim-shirt', name: 'Old Name', seller: seller) }
    end

    let(:row_data) do
      csv_row_hash('slug' => 'denim-shirt', 'name' => 'New Name', 'price' => '1.00')
    end

    it 'updates the seller\'s own product in place' do
      product = subject.process!

      expect(product.id).to eq(mine.id)
      expect(mine.reload.name).to eq('New Name')
    end
  end
end
