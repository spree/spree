require 'spec_helper'

# A seller's CSV import runs the operator's pipeline, narrowed twice: it may
# only resolve onto that seller's own products, and what it creates is theirs
# and lands as a draft. Both narrowings live in the row processor rather than
# in a controller, because rows are processed in a background job long after
# any request scope is gone.
RSpec.describe Spree::Imports::RowProcessors::ProductVariant, 'for a seller-owned import', type: :service do
  subject { described_class.new(row) }

  let(:store) { Spree::Store.default }
  let(:seller) { create(:seller, store: store) }
  let(:other_seller) { create(:seller, store: store) }

  # A real seller's staff member: their role is held on the seller, never on
  # the store. The factory's default user is a store admin, whose blanket
  # access would hide whether the scoping below actually works.
  let(:seller_role) { create(:role, name: 'Seller', resource: seller, permissions: %w[write_products]) }
  let(:seller_user) do
    create(:admin_user, :without_admin_role).tap { |user| seller.add_user(user, seller_role) }
  end
  let(:import) { create(:product_import, store: store, seller: seller, user: seller_user) }
  let(:row) { create(:import_row, import: import, data: row_data.to_json) }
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
      let(:import) { create(:product_import, store: store) }

      it 'still honours the column' do
        expect(subject.process!.status).to eq('active')
      end
    end
  end

  describe 'reach' do
    let!(:theirs) do
      create(:product, slug: 'denim-shirt', name: 'Their Shirt', seller: other_seller, store: store)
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
      create(:product, slug: 'their-lamp', seller: other_seller, store: store).tap do |product|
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
      let(:import) { create(:product_import, store: store) }

      it 'still creates the type it was given' do
        expect { subject.process! }.to change(Spree::ProductType, :count).by(1)
      end
    end
  end

  # The columns the seller products endpoint refuses are dropped too, on a
  # product the marketplace already approved as much as on a new one.
  describe 'what the seller API withholds' do
    let!(:mine) { create(:product, slug: 'denim-shirt', name: 'Denim Shirt', seller: seller, store: store, status: 'active') }
    let!(:reduced) { create(:tax_category, store: store, name: 'Reduced') }
    let!(:definition) do
      create(:custom_field_definition, store: store, resource_type: 'Spree::Product', namespace: 'internal', key: 'margin')
    end

    let(:row_data) do
      csv_row_hash('slug' => 'denim-shirt', 'name' => 'Denim Shirt', 'price' => '1.00',
                   'tax_category' => 'Reduced', 'image1_src' => 'https://example.com/a.jpg').
        merge('custom_field.internal.margin' => 'low')
    end

    before do
      create(:import_mapping, import: import, schema_field: 'custom_field.internal.margin', file_column: 'custom_field.internal.margin')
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
      let(:import) { create(:product_import, store: store) }

      it 'still writes them' do
        expect { subject.process! }.to have_enqueued_job(Spree::Images::SaveFromUrlJob)
        expect(mine.reload.default_variant.tax_category).to eq(reduced)
        expect(mine.custom_fields.sole.value).to eq('low')
      end
    end
  end

  # A seller builds variants from the marketplace's option types and values
  # and never adds to them, so a name the store lacks fails the row with
  # nothing written. The operator's import creates them as it always has.
  describe 'option types and values' do
    let!(:product) { create(:product, slug: 'denim-shirt', name: 'Denim Shirt', seller: seller, store: store) }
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
        to raise_error(ArgumentError, 'The marketplace has no option type named Finish.')
      expect(vocabulary_and_variant_counts).to eq(before)
    end

    it 'fails the row on a value the option type does not offer, creating nothing' do
      create(:option_type, store: store, name: 'finish', label: 'Finish')
      before = vocabulary_and_variant_counts

      expect { described_class.new(row).process! }.
        to raise_error(ArgumentError, 'Finish has no value named Green.')
      expect(vocabulary_and_variant_counts).to eq(before)
    end

    it "builds the variant from the marketplace's option type and value" do
      finish = create(:option_type, store: store, name: 'finish', label: 'Finish')
      green = create(:option_value, option_type: finish, name: 'green', label: 'Green')

      expect { subject.process! }.not_to change(Spree::OptionType, :count)
      expect(product.variants.find_by(sku: 'DENIM-GREEN').option_values).to eq([green])
    end

    context 'when the import is the operator\'s own' do
      let(:import) { create(:product_import, store: store) }

      it 'still creates the option type and value it was given' do
        expect { subject.process! }.to change(Spree::OptionType, :count).by(1).
          and change(Spree::OptionValue, :count).by(1)
      end
    end
  end

  describe 'inventory' do
    let!(:seller_location) do
      create(:stock_location, seller: seller, store: store, name: "#{seller.name} warehouse",
                              default: false)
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
      let(:marketplace_namesake) { create(:stock_location, store: store, name: 'Shared name') }
      # Created after its namesake, so an unscoped lookup would find the marketplace's first.
      let!(:seller_location) do
        marketplace_namesake
        create(:stock_location, seller: seller, store: store, name: 'Shared name', default: false)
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
      create(:product, slug: 'denim-shirt', name: 'Old Name', seller: seller, store: store)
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
