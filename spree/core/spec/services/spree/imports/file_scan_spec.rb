require 'spec_helper'

RSpec.describe Spree::Imports::FileScan do
  let(:store) { Spree::Store.default }

  def mapped_import(factory, csv)
    import = create(factory, store: store)
    import.attachment.attach(io: StringIO.new(csv), filename: 'file.csv', content_type: 'text/csv')
    Spree.import_start_mapping_workflow.call(import: import)
    import.reload
  end

  describe 'a products file' do
    let(:csv) do
      <<~CSV
        slug,sku,name,price,option1_name,option1_value,inventory_count,stock_location
        existing-tee,TEE-S,Existing tee,10,Size,S,,
        existing-tee,TEE-M,,10,Size,M,,
        new-cap,CAP,New cap,15,,,4,Back room
        other-cap,CAP,Other cap,15,,,,
        ,ORPHAN,No slug,5,,,,
      CSV
    end

    before { create(:product, slug: 'existing-tee', store: store) }

    it 'counts rows, groups, new and existing products, and lists the problems' do
      import = mapped_import(:product_import, csv)

      result = import.scan_class.new(import).call

      expect(result['rows_count']).to eq(5)
      expect(result['groups_count']).to eq(3)
      expect(result['preflight']).to include('key_field' => 'slug', 'records_count' => 3, 'existing_count' => 1, 'new_count' => 2)
      problems = result['preflight']['problems'].index_by { |problem| problem['code'] }
      expect(problems['duplicate_sku']).to include('value' => 'cap', 'rows' => [3, 4])
      expect(problems['unknown_stock_location']).to include('value' => 'back room', 'rows' => [3])
      expect(problems['missing_key']).to include('count' => 1, 'rows' => [5])
      expect(problems['missing_key']['message']).to eq('1 row has no Slug.')
    end

    it 'samples the first product as Spree will write it, with its currency' do
      import = mapped_import(:product_import, csv)

      sample = import.scan_class.new(import).call.dig('preflight', 'sample')

      expect(sample).to include('name' => 'Existing tee', 'price' => '10', 'currency' => store.default_currency)
    end
  end

  describe 'a customers file' do
    it 'matches customers on their email and collects scan fields' do
      create(:user, email: 'ann@example.com')
      import = mapped_import(:customer_import, "email,first_name\nann@example.com,Ann\nbob@example.com,Bob\n,Nobody\n")
      allow(import.class).to receive(:scan_fields).and_return(%w[first_name])

      result = import.scan_class.new(import).call

      expect(result['preflight']).to include('records_count' => 2, 'existing_count' => 1, 'new_count' => 1)
      expect(result['values']).to eq('first_name' => %w[Ann Bob Nobody])
      expect(import.class.new.scan_class).to eq(Spree::Imports::FileScans::Customers)
    end
  end

  it 'keeps a bounded number of problems and values, and says so' do
    stub_const('Spree::Imports::FileScan::LISTED_PROBLEMS', 2)
    stub_const('Spree::Imports::FileScan::LISTED_VALUES', 2)
    import = mapped_import(:product_import, "slug,sku,stock_location,inventory_count\na,A,One,1\nb,B,Two,1\nc,C,Three,1\n")
    allow(import.class).to receive(:scan_fields).and_return(%w[sku])

    result = import.scan_class.new(import).call

    expect(result['preflight']['problems'].size).to eq(2)
    expect(result['preflight']['problems_truncated']).to be(true)
    expect(result['values']['sku'].size).to eq(2)
    expect(result['values_truncated']).to be(true)
  end

  describe Spree::Imports::ScanJob do
    it 'stores the result on the import' do
      import = mapped_import(:customer_import, "email\nann@example.com\n")
      token = import.scan['token']

      described_class.perform_now(import.id, token)

      expect(import.reload.scan).to include('status' => 'completed', 'rows_count' => 1, 'token' => token)
      expect(import.scanned_values('email')).to eq([])
    end

    it 'writes nothing when a newer scan replaced it' do
      import = mapped_import(:customer_import, "email\nann@example.com\n")

      described_class.perform_now(import.id, 'stale')

      expect(import.reload.scan['status']).to eq('running')
    end

    it 'records any other error as a failed scan' do
      import = mapped_import(:customer_import, "email\nann@example.com\n")
      allow_any_instance_of(Spree::Imports::FileScans::Customers).to receive(:call).and_raise(NoMethodError, 'boom')

      described_class.perform_now(import.id, import.scan['token'])

      expect(import.reload.scan).to include('status' => 'failed', 'error' => I18n.t('spree.import_scan_failed'))
    end

    it 'records a file that cannot be read' do
      import = mapped_import(:customer_import, "email\nann@example.com\n")
      import.attachment.attach(io: StringIO.new("email\n\"unclosed\n"), filename: 'bad.csv', content_type: 'text/csv')

      described_class.perform_now(import.id, import.scan['token'])

      expect(import.reload.scan['status']).to eq('failed')
      expect(import.scan['error']).to be_present
    end
  end
end
