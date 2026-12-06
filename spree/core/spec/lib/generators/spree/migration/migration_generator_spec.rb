require 'spec_helper'
require 'fileutils'
require 'rails/generators'
require 'generators/spree/migration/migration_generator'

RSpec.describe Spree::MigrationGenerator, type: :generator do
  let(:destination) { File.expand_path('../../../../../tmp/migration_generator_test', __dir__) }

  before do
    FileUtils.rm_rf(destination)
    FileUtils.mkdir_p(destination)
  end

  after do
    FileUtils.rm_rf(destination)
  end

  def run_generator(argv)
    described_class.start(argv, destination_root: destination)

    File.read(Dir[File.join(destination, 'db/migrate/*.rb')].first)
  end

  it 'adds a nullable reference with an index and no foreign key constraint' do
    migration = run_generator(['AddSizeGuideToSpreeProducts', 'size_guide:belongs_to'])

    expect(migration).to include('add_reference :spree_products, :size_guide, foreign_key: false')
  end

  it 'keeps null: false on a reference written with !' do
    migration = run_generator(['AddSizeGuideToSpreeProducts', 'size_guide:belongs_to!'])

    expect(migration).to include('add_reference :spree_products, :size_guide, null: false, foreign_key: false')
  end

  it 'keeps null: false on a reference in a new table' do
    migration = run_generator(['CreateSpreeSizeCharts', 'size_guide:belongs_to'])

    expect(migration).to include('t.belongs_to :size_guide, null: false, foreign_key: false')
  end

  it 'adds a nullable polymorphic reference and leaves other columns as Rails writes them' do
    migration = run_generator(['AddOwnerToSpreeNotes', 'owner:belongs_to{polymorphic}', 'position:integer'])

    expect(migration).to include("add_reference :spree_notes, :owner, polymorphic: true\n")
    expect(migration).to include('add_column :spree_notes, :position, :integer')
  end
end
