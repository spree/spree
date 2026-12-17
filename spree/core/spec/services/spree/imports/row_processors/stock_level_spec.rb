require 'spec_helper'

RSpec.describe Spree::Imports::RowProcessors::StockLevel, type: :service do
  let(:store) { @default_store }
  let(:import) { create(:stock_levels_import, store: store) }
  let(:csv_row_headers) { Spree::ImportSchemas::StockLevels.new.headers }

  let!(:warehouse) { create(:stock_location, store: store, name: 'Brooklyn', admin_name: 'BK-1') }
  let(:product) { create(:product, store: store, slug: 'denim-jacket') }
  let!(:variant) { create(:variant, product: product, sku: 'DENIM-M') }

  before do
    Spree.import_start_mapping_workflow.call(import: import)
  end

  def process(attrs)
    row = create(:import_row, import: import, data: csv_row_headers.index_with { |header| attrs[header] }.to_json)
    described_class.new(row).process!
  end

  def count_at(location, of: variant)
    of.stock_levels.find_by(stock_location: location)&.count_on_hand
  end

  it 'sets the count absolutely, recording the difference as an adjustment' do
    variant.set_stock(4, nil, warehouse)

    level = process('sku' => 'denim-m', 'stock_location' => 'brooklyn', 'count_on_hand' => '10')

    expect(level).to be_a(Spree::StockLevel)
    expect(count_at(warehouse)).to eq(10)
    expect(level.stock_movements.last).to have_attributes(quantity: 6, kind: 'adjusted')
  end

  it 'makes the count match the file again on a re-import' do
    process('sku' => 'DENIM-M', 'stock_location' => 'Brooklyn', 'count_on_hand' => '10')
    process('sku' => 'DENIM-M', 'stock_location' => 'Brooklyn', 'count_on_hand' => '0')

    expect(count_at(warehouse)).to eq(0)
  end

  it 'keeps each location of a multi-location inventory apart' do
    other = create(:stock_location, store: store, name: 'Queens')

    process('sku' => 'DENIM-M', 'stock_location' => 'Brooklyn', 'count_on_hand' => '3')
    process('sku' => 'DENIM-M', 'stock_location' => 'Queens', 'count_on_hand' => '7')

    expect([count_at(warehouse), count_at(other)]).to eq([3, 7])
  end

  it 'finds a location by its internal name too' do
    process('sku' => 'DENIM-M', 'stock_location' => 'bk-1', 'count_on_hand' => '5')

    expect(count_at(warehouse)).to eq(5)
  end

  it "prefers a location's name to another's internal name, and fails a row two internal names match" do
    annex = create(:stock_location, store: store, name: 'Brooklyn Annex', admin_name: 'Brooklyn')
    process('sku' => 'DENIM-M', 'stock_location' => 'Brooklyn', 'count_on_hand' => '5')
    expect(count_at(warehouse)).to eq(5)
    expect(count_at(annex)).to be_nil

    create(:stock_location, store: store, name: 'Queens', admin_name: 'East')
    create(:stock_location, store: store, name: 'Bronx', admin_name: 'East')
    expect { process('sku' => 'DENIM-M', 'stock_location' => 'East', 'count_on_hand' => '5') }.
      to raise_error(ArgumentError, /More than one stock location/)
  end

  it 'sets backorderable when the column says so, and leaves it alone when blank' do
    process('sku' => 'DENIM-M', 'stock_location' => 'Brooklyn', 'count_on_hand' => '1', 'backorderable' => 'yes')
    process('sku' => 'DENIM-M', 'stock_location' => 'Brooklyn', 'count_on_hand' => '2')

    expect(variant.stock_levels.find_by(stock_location: warehouse)).to be_backorderable
  end

  context 'without a SKU' do
    let(:size) { create(:option_type, name: 'size', label: 'Size') }
    let(:color) { create(:option_type, name: 'color', label: 'Color') }
    let!(:large_blue) do
      create(:variant, product: product, sku: '', option_values: [
        create(:option_value, option_type: size, label: 'Extra Large'),
        create(:option_value, option_type: color, label: 'Blue')
      ])
    end

    it 'matches the variant by slug and option values, in any order' do
      process('slug' => 'Denim-Jacket', 'option1_value' => 'blue', 'option2_value' => 'Extra Large',
              'stock_location' => 'Brooklyn', 'count_on_hand' => '12')

      expect(count_at(warehouse, of: large_blue)).to eq(12)
    end

    it 'fails a row whose options name no single variant' do
      expect do
        process('slug' => 'denim-jacket', 'option1_value' => 'Red', 'stock_location' => 'Brooklyn', 'count_on_hand' => '1')
      end.to raise_error(ArgumentError, /has no single variant with the options Red/)
    end

    it 'fails a row with neither a SKU nor a slug' do
      expect { process('stock_location' => 'Brooklyn', 'count_on_hand' => '1') }.
        to raise_error(ArgumentError, I18n.t('spree.stock_level_import_sku_or_slug_required'))
    end
  end

  it 'fails a row naming an unknown location, and never creates one' do
    expect { process('sku' => 'DENIM-M', 'stock_location' => 'Atlantis', 'count_on_hand' => '1') }.
      to raise_error(ArgumentError, /no stock location named Atlantis/)
    expect(Spree::StockLocation.where(name: 'Atlantis')).to be_empty
  end

  it 'fails a row with a count that is not a whole number of zero or more' do
    expect { process('sku' => 'DENIM-M', 'stock_location' => 'Brooklyn', 'count_on_hand' => '2.5') }.
      to raise_error(ArgumentError, /got 2.5/)
    expect { process('sku' => 'DENIM-M', 'stock_location' => 'Brooklyn', 'count_on_hand' => '-2') }.
      to raise_error(ArgumentError, /got -2/)
    expect { process('sku' => 'DENIM-M', 'stock_location' => 'Brooklyn', 'count_on_hand' => '100000000000') }.
      to raise_error(ArgumentError, /got 100000000000/)
  end

  it 'fails a row with an unknown SKU' do
    expect { process('sku' => 'NOPE', 'stock_location' => 'Brooklyn', 'count_on_hand' => '1') }.
      to raise_error(ArgumentError, /SKU NOPE/)
  end

  it "never reaches another store's variants" do
    other_store = create(:store)
    create(:variant, product: create(:product, store: other_store), sku: 'ELSEWHERE')

    expect { process('sku' => 'ELSEWHERE', 'stock_location' => 'Brooklyn', 'count_on_hand' => '1') }.
      to raise_error(ArgumentError, /SKU ELSEWHERE/)
  end

  context "on a seller's import" do
    let(:import) { create(:stock_levels_import, :for_seller, store: store) }
    let(:seller) { import.seller }
    let(:seller_product) { create(:product, store: store, seller: seller) }
    let!(:seller_variant) { create(:variant, product: seller_product, sku: 'SELLER-1') }
    let!(:seller_location) { create(:stock_location, store: store, seller: seller, name: 'Seller shed') }

    it "writes the seller's own variant at the seller's own location" do
      process('sku' => 'SELLER-1', 'stock_location' => 'Seller shed', 'count_on_hand' => '4')

      expect(count_at(seller_location, of: seller_variant)).to eq(4)
    end

    it "never reaches the marketplace's variants or locations" do
      expect { process('sku' => 'DENIM-M', 'stock_location' => 'Seller shed', 'count_on_hand' => '1') }.
        to raise_error(ArgumentError, /SKU DENIM-M/)
      expect { process('sku' => 'SELLER-1', 'stock_location' => 'Brooklyn', 'count_on_hand' => '1') }.
        to raise_error(ArgumentError, /no stock location named Brooklyn/)
    end
  end
end
