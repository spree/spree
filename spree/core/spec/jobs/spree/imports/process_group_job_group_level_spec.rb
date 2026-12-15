require 'spec_helper'

RSpec.describe Spree::Imports::ProcessGroupJob, 'group-level processing', type: :job do
  let(:store) { @default_store }

  # A purchase-order import that writes each reference as one unit.
  let(:grouped_type) do
    Class.new(Spree::Imports::PurchaseOrders) do
      class_attribute :written, default: []

      def process_group!(rows, **)
        raise ArgumentError, 'bad group' if rows.any? { |row| row.data_json['sku'] == 'BAD' }

        self.class.written += [rows.map(&:row_number)]
        Spree::Supplier.create!(store: store, name: rows.first.data_json['reference'])
      end
    end
  end

  before do
    stub_const('Spree::Imports::GroupedTest', grouped_type)
    stub_const('Spree::ImportSchemas::GroupedTest', Spree::ImportSchemas::PurchaseOrders)
    allow(Spree).to receive(:import_types).and_return(Spree.import_types + [Spree::Imports::GroupedTest])
  end

  let!(:import) do
    create(:import, store: store, type: 'Spree::Imports::GroupedTest', status: :processing,
                    processing_groups_count: 1, completed_groups_count: 0)
  end

  def add_row(number, sku)
    create(:import_row, import: import, row_number: number, status: :pending,
                        data: { 'reference' => 'PO-1', 'sku' => sku }.to_json)
  end

  it 'hands every row of the group to one call and completes them with the same item' do
    rows = [add_row(1, 'A'), add_row(2, 'B')]

    described_class.perform_now(import.id, rows.map(&:id))

    expect(grouped_type.written).to eq([[1, 2]])
    rows.each(&:reload)
    expect(rows.map(&:status)).to all(eq('completed'))
    expect(rows.map(&:item).uniq).to eq([Spree::Supplier.find_by!(name: 'PO-1')])
    expect(import.reload.status).to eq('completed')
  end

  it 'fails every row with the same error and writes nothing when one row is bad' do
    rows = [add_row(1, 'A'), add_row(2, 'BAD')]

    expect { described_class.perform_now(import.id, rows.map(&:id)) }.not_to change(Spree::Supplier, :count)

    rows.each(&:reload)
    expect(rows.map(&:status)).to all(eq('failed'))
    expect(rows.map(&:validation_errors)).to all(eq('bad group'))
  end

  it 'rolls back what the group wrote before it failed' do
    grouped_type.class_eval do
      def process_group!(*, **)
        Spree::Supplier.create!(store: store, name: 'Half written')
        raise ArgumentError, 'second half failed'
      end
    end
    rows = [add_row(1, 'A')]

    expect { described_class.perform_now(import.id, rows.map(&:id)) }.not_to change(Spree::Supplier, :count)
    expect(rows.first.reload.status).to eq('failed')
  end

  it 'fails a group above the row limit without processing it' do
    allow(Spree::Config).to receive(:max_import_group_rows).and_return(1)
    rows = [add_row(1, 'A'), add_row(2, 'B')]

    described_class.perform_now(import.id, rows.map(&:id))

    expect(grouped_type.written).to be_empty
    rows.each(&:reload)
    expect(rows.map(&:status)).to all(eq('failed'))
    expect(rows.first.validation_errors).to include('2 rows')
  end

  it 'retries a failed group as a whole' do
    rows = [add_row(1, 'A'), add_row(2, 'B')]
    rows.each { |row| row.update_columns(status: 'failed', validation_errors: 'earlier') }

    described_class.perform_now(import.id, rows.map(&:id))

    rows.each(&:reload)
    expect(rows.map(&:status)).to all(eq('completed'))
    expect(rows.map(&:validation_errors)).to all(be_nil)
  end
end
