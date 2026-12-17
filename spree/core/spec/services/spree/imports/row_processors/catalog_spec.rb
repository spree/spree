require 'spec_helper'

RSpec.describe Spree::Imports::RowProcessors::Catalog, type: :service do
  let(:store) { @default_store }
  let(:import) { create(:catalogs_import, store: store) }
  let(:csv_row_headers) { Spree::ImportSchemas::Catalogs.new.headers }

  let(:product) { create(:product, store: store) }
  let!(:variant) { create(:variant, product: product, sku: 'DENIM-M') }
  let(:other_product) { create(:product, store: store) }
  let!(:other_variant) { create(:variant, product: other_product, sku: 'TEE-S') }

  before do
    Spree.import_start_mapping_workflow.call(import: import)
  end

  def process(attrs)
    row = create(:import_row, import: import, data: csv_row_headers.index_with { |header| attrs[header] }.to_json)
    described_class.new(row).process!
  end

  def price_in(price_list, of: variant, currency: 'USD')
    price_list.prices.find_by(variant: of, currency: currency, min_quantity: 1)
  end

  it 'creates an inactive catalog with its own price list, its products and their fixed prices' do
    catalog = process('catalog' => 'Wholesale', 'sku' => 'denim-m', 'price' => '40.00', 'compare_at_price' => '55.00')
    process('catalog' => 'wholesale', 'sku' => 'TEE-S', 'price' => '9.50')

    expect(Spree::Catalog.count).to eq(1)
    expect(catalog).to have_attributes(name: 'Wholesale', active: false)
    expect(catalog.reload.products).to contain_exactly(product, other_product)
    expect(price_in(catalog.price_list)).to have_attributes(amount: 40, compare_at_amount: 55)
    expect(price_in(catalog.price_list, of: other_variant).amount).to eq(9.5)
  end

  it 'adds to a catalog the store already has, giving one priced at base a list' do
    existing = create(:catalog, store: store, name: 'VIP')

    expect(process('catalog' => 'VIP', 'sku' => 'DENIM-M', 'price' => '30')).to eq(existing)
    expect(price_in(existing.reload.price_list).amount).to eq(30)
  end

  it "keeps a price's compare-at when the file has no such column" do
    import.mappings.find_by(schema_field: 'compare_at_price').update!(file_column: nil)
    catalog = process('catalog' => 'Wholesale', 'sku' => 'DENIM-M', 'price' => '40', 'compare_at_price' => '55')
    price_in(catalog.price_list).update!(compare_at_amount: 70)

    process('catalog' => 'Wholesale', 'sku' => 'DENIM-M', 'price' => '42')

    expect(price_in(catalog.price_list)).to have_attributes(amount: 42, compare_at_amount: 70)
  end

  it 'takes a product out when the row is not published' do
    catalog = process('catalog' => 'Wholesale', 'sku' => 'DENIM-M', 'price' => '40')

    process('catalog' => 'Wholesale', 'sku' => 'DENIM-M', 'published' => 'false')

    expect(catalog.reload.products).to be_empty
  end

  it 'creates nothing for a row it then fails' do
    expect { process('catalog' => 'Wholesale', 'sku' => 'DENIM-M', 'price' => '-1') }.to raise_error(ArgumentError)
    expect(Spree::Catalog.count).to eq(0)

    refused = Spree::ServiceModule::Result.new(false, nil, Spree::ServiceModule::ResultError.new('refused'))
    allow(Spree::Prices::BulkUpsert).to receive(:new).and_return(instance_double(Spree::Prices::BulkUpsert, call: refused))
    expect { process('catalog' => 'Wholesale', 'sku' => 'DENIM-M', 'price' => '10') }.to raise_error(ArgumentError, /refused/)
    expect(Spree::Catalog.count).to eq(0)
  end

  it 'takes a product out of a catalog priced at base without giving it a list' do
    catalog = create(:catalog, store: store, name: 'VIP')
    catalog.add_products([product.id, other_product.id])

    process('catalog' => 'VIP', 'sku' => 'DENIM-M', 'published' => 'false')

    expect(catalog.reload.products).to contain_exactly(other_product)
    expect(catalog.price_list).to be_nil
  end

  it 'fails a row whose catalog lost its price list after it was read' do
    catalog = process('catalog' => 'VIP', 'sku' => 'DENIM-M', 'price' => '30')
    allow(Spree::PriceList).to receive(:lock).and_return(Spree::PriceList.where(id: nil))

    expect { process('catalog' => 'VIP', 'sku' => 'TEE-S', 'price' => '9') }.
      to raise_error(ArgumentError, /price list of VIP changed/)
    expect(catalog.reload.products).to contain_exactly(product)
  end

  it 'never takes the last product out of an active catalog' do
    catalog = process('catalog' => 'VIP', 'sku' => 'DENIM-M', 'price' => '30')
    catalog.update!(active: true)

    expect { process('catalog' => 'VIP', 'sku' => 'DENIM-M', 'price' => '30', 'published' => 'false') }.
      to raise_error(ArgumentError, /last product/)
    expect(catalog.reload.products).to contain_exactly(product)
  end

  it 'refuses a row from someone who may not manage catalogs' do
    allow_any_instance_of(Spree::Ability).to receive(:can?).and_call_original
    allow_any_instance_of(Spree::Ability).to receive(:can?).with(:update, Spree::Catalog).and_return(false)

    expect { process('catalog' => 'Wholesale', 'sku' => 'DENIM-M', 'price' => '10') }.
      to raise_error(ArgumentError, /permission to manage catalogs/)
  end

  it 'refuses a catalog the importer may not manage, even when they may manage others' do
    create(:catalog, store: store, name: 'Partners')
    allow_any_instance_of(Spree::Ability).to receive(:can?).and_call_original
    allow_any_instance_of(Spree::Ability).to receive(:can?).with(:update, an_instance_of(Spree::Catalog)).and_return(false)

    expect { process('catalog' => 'Partners', 'sku' => 'DENIM-M', 'price' => '10') }.
      to raise_error(ArgumentError, /permission to manage catalogs/)
  end

  it 'fails a row with a malformed or negative price' do
    expect { process('catalog' => 'Wholesale', 'sku' => 'DENIM-M', 'price' => '1,599.99') }.
      to raise_error(ArgumentError, /price must be a number/)
    expect { process('catalog' => 'Wholesale', 'sku' => 'DENIM-M', 'price' => '-1') }.
      to raise_error(ArgumentError, /price must be a number/)
  end

  it 'fails a row with an unknown SKU or an unsupported currency' do
    expect { process('catalog' => 'Wholesale', 'sku' => 'NOPE', 'price' => '1') }.
      to raise_error(ArgumentError, /SKU NOPE/)
    expect { process('catalog' => 'Wholesale', 'sku' => 'DENIM-M', 'price' => '1', 'currency' => 'XXX') }.
      to raise_error(ArgumentError, /does not sell in XXX/)
  end
end
