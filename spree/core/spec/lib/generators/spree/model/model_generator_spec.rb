require 'spec_helper'
require 'fileutils'
require 'rails/generators'
require 'generators/rspec/model/model_generator'
require 'generators/spree/model/model_generator'

RSpec.describe Spree::ModelGenerator, type: :generator do
  let(:destination) { File.expand_path('../../../../../tmp/generator_test', __dir__) }

  before do
    FileUtils.rm_rf(destination)
    FileUtils.mkdir_p(destination)
  end

  after do
    FileUtils.rm_rf(destination)
  end

  # `--force` skips collision check with dummy app constants.
  # `--migration` ensures Rails emits a migration even on re-runs.
  def run_generator(argv)
    described_class.start(argv + ['--force', '--migration'], destination_root: destination)

    model_path = Dir[File.join(destination, 'app/models/spree/*.rb')].first
    migration_path = Dir[File.join(destination, 'db/migrate/*.rb')].first

    {
      model: model_path && File.read(model_path),
      migration: migration_path && File.read(migration_path)
    }
  end

  it 'writes a model spec, but no factory for it, in an app that has Factory Bot as its fixture replacement' do
    # What `g.fixture_replacement :factory_bot` sets, before the generator loads.
    allow(Rspec::Generators::ModelGenerator.class_options[:fixture_replacement]).to receive(:default).and_return('factory_bot')
    run_generator(['Brand', 'name:string', '--test-framework=rspec'])

    files = Dir[File.join(destination, '{spec,test}/**/*')].select { |path| File.file?(path) }
    expect(files.map { |path| path.delete_prefix("#{destination}/") }).to eq(['spec/models/brand_spec.rb'])
  end

  describe 'model file' do
    it 'inherits from Spree.base_class by default' do
      result = run_generator(['Brand', 'name:string'])

      expect(result[:model]).to include('class Brand < Spree.base_class')
    end

    it 'lives under app/models/spree/ regardless of how the class is named' do
      run_generator(['Spree::Brand', 'name:string'])

      expect(File.exist?(File.join(destination, 'app/models/spree/brand.rb'))).to be true
    end

    it 'declares has_prefix_id derived from the snake_cased class name' do
      result = run_generator(['Brand', 'name:string'])

      expect(result[:model]).to include('has_prefix_id :brand')
    end

    it 'accepts an explicit --id-prefix override' do
      result = run_generator(['Brand', 'name:string', '--id-prefix=br'])

      expect(result[:model]).to include('has_prefix_id :br')
    end

    it 'drops the underscores from a multi-word name, so its prefixed IDs decode' do
      result = run_generator(['SizeGuide', 'name:string'])

      expect(result[:model]).to include('has_prefix_id :sizeguide')

      prefixed_id = "sizeguide_#{Spree::PrefixedId::SQIDS.encode([42])}"
      expect(Spree::PrefixedId.prefixed_id?(prefixed_id)).to be true
      expect(Spree::PrefixedId.decode_prefixed_id(prefixed_id)).to eq(42)
    end

    it 'refuses an --id-prefix that a prefixed ID could not be decoded with, before writing anything' do
      %w[size_guide sg2].each do |prefix|
        expect { run_generator(['SizeGuide', 'name:string', "--id-prefix=#{prefix}"]) }.
          to output(/--id-prefix must be lowercase letters only.*#{prefix}/).to_stderr

        expect(Dir[File.join(destination, '**/*.rb')]).to be_empty
      end
    end

    it 'adds acts_as_paranoid when --paranoid is set' do
      result = run_generator(['Brand', 'name:string', '--paranoid'])

      expect(result[:model]).to include('acts_as_paranoid')
    end

    it 'includes CustomFields concerns when --custom_fields is set' do
      result = run_generator(['Brand', 'name:string', '--custom_fields'])

      expect(result[:model]).to include('include Spree::HasCustomFields')
      expect(result[:model]).to include('include Spree::Metadata')
    end

    it 'declares the Ransack allowlist tuple (attributes, associations, scopes)' do
      result = run_generator(['Brand', 'name:string', 'active:boolean'])

      expect(result[:model]).to include('self.whitelisted_ransackable_attributes = %w[name active]')
      expect(result[:model]).to include('self.whitelisted_ransackable_associations = %w[]')
      expect(result[:model]).to include('self.whitelisted_ransackable_scopes = %w[]')
    end

    it 'adds presence validations for non-boolean scalar attributes, and refuses a null boolean' do
      result = run_generator(['Brand', 'name:string', 'active:boolean'])

      expect(result[:model]).to include('validates :name, presence: true')
      expect(result[:model]).to include('validates :active, inclusion: { in: [true, false] }')
      expect(result[:model]).not_to include('validates :active, presence')
    end

    it 'publishes lifecycle events by default' do
      result = run_generator(['Brand', 'name:string'])

      expect(result[:model]).to include('publishes_lifecycle_events')
    end

    it 'omits lifecycle events when --no-lifecycle-events is set' do
      result = run_generator(['Brand', 'name:string', '--no-lifecycle-events'])

      expect(result[:model]).not_to include('publishes_lifecycle_events')
    end

    it 'scopes the model to a store by default' do
      result = run_generator(['Brand', 'name:string'])

      expect(result[:model]).to include('include Spree::SingleStoreResource')
    end

    it 'omits store scoping when --no-store-scoped is set' do
      result = run_generator(['Country', 'name:string', '--no-store-scoped'])

      expect(result[:model]).not_to include('Spree::SingleStoreResource')
    end

    it 'keeps uniqueness store-scoped when the store reference is declared explicitly' do
      result = run_generator(['Brand', 'slug:string:uniq', 'store:references'])

      expect(result[:model]).to include('uniqueness: { scope: [:store_id, *spree_base_uniqueness_scope] }')
      expect(result[:migration]).to include('add_index :spree_brands, [:store_id, :slug], unique: true')
      expect(result[:migration].scan('t.references :store').size).to eq(1)
    end

    it 'does not add the concern when the attributes already declare a store reference' do
      result = run_generator(['Brand', 'name:string', 'store:references'])

      expect(result[:model]).not_to include('Spree::SingleStoreResource')
      expect(result[:model]).to include('belongs_to :store')
    end

    it 'scopes a uniqueness validation to the store for :uniq fields' do
      result = run_generator(['Brand', 'slug:string:uniq'])

      expect(result[:model]).to include('validates :slug, presence: true, uniqueness: { scope: [:store_id, *spree_base_uniqueness_scope] }')
    end

    it 'falls back to spree_base_uniqueness_scope alone when not store-scoped' do
      result = run_generator(['Country', 'iso:string:uniq', '--no-store-scoped'])

      expect(result[:model]).to include('validates :iso, presence: true, uniqueness: { scope: [*spree_base_uniqueness_scope] }')
    end
  end

  describe 'belongs_to class_name resolution' do
    it 'defaults to Spree::<CamelCasedName> when the attribute name has no special handling' do
      result = run_generator(['Variant', 'product:references'])

      expect(result[:model]).to include("belongs_to :product, class_name: 'Spree::Product'")
    end

    it 'resolves to Spree.customer_class for user/user_id attributes' do
      result = run_generator(['UserPreference', 'user:references'])

      expect(result[:model]).to include('belongs_to :user, class_name: "::#{Spree.customer_class}"')
    end

    it 'resolves to Spree.admin_user_class for admin-user-shaped column names' do
      result = run_generator(['Audit', 'admin_user:references', 'created_by:references', 'approver:references'])

      expect(result[:model]).to include('belongs_to :admin_user, class_name: "::#{Spree.admin_user_class}"')
      expect(result[:model]).to include('belongs_to :created_by, class_name: "::#{Spree.admin_user_class}"')
      expect(result[:model]).to include('belongs_to :approver, class_name: "::#{Spree.admin_user_class}"')
    end

    it 'respects an explicit class hint on the attribute spec' do
      result = run_generator(['Note', 'category:references{TaxonCategory}'])

      expect(result[:model]).to include("belongs_to :category, class_name: 'TaxonCategory'")
    end

    it 'omits class_name and emits polymorphic: true for polymorphic references' do
      result = run_generator(['CustomField', 'resource:references{polymorphic}'])

      expect(result[:model]).to include('belongs_to :resource, polymorphic: true')
      expect(result[:model]).not_to include('class_name:')
    end
  end

  describe 'migration file' do
    it 'targets the spree_<plural> table' do
      result = run_generator(['Brand', 'name:string'])

      expect(result[:migration]).to include('create_table :spree_brands')
    end

    it 'emits null: false on every scalar column' do
      result = run_generator(['Brand', 'name:string', 'active:boolean', 'rating:decimal'])

      expect(result[:migration]).to include('t.string :name, null: false')
      expect(result[:migration]).to include('t.boolean :active, null: false')
      expect(result[:migration]).to include('t.decimal :rating, null: false')
    end

    it 'defaults a boolean column to false, so a record created without it is valid' do
      result = run_generator(['Brand', 'name:string', 'active:boolean'])

      expect(result[:migration]).to include('t.boolean :active, null: false, default: false')
    end

    it 'takes a boolean default in braces, keeping its index and Ransack name' do
      result = run_generator(['Brand', 'name:string', 'active:boolean{true}', 'featured:boolean{false}:index'])

      expect(result[:migration]).to include('t.boolean :active, null: false, default: true')
      expect(result[:migration]).to include('t.boolean :featured, null: false, default: false')
      expect(result[:migration]).to include('add_index :spree_brands, :featured')
      expect(result[:model]).to include('self.whitelisted_ransackable_attributes = %w[name active featured]')
    end

    it 'hands the test framework attributes it can parse when a boolean has a default' do
      expect { run_generator(['Brand', 'active:boolean{true}', '--test-framework=rspec']) }.not_to output.to_stderr

      expect(Dir[File.join(destination, 'spec/models/**/brand_spec.rb')]).not_to be_empty
    end

    it 'gives no default to a non-boolean column' do
      result = run_generator(['Brand', 'name:string', 'rating:decimal'])

      expect(result[:migration]).to include("t.string :name, null: false\n")
      expect(result[:migration]).to include("t.decimal :rating, null: false\n")
    end

    it 'explicitly sets foreign_key: false on t.references to match Spree conventions' do
      result = run_generator(['Variant', 'product:references'])

      expect(result[:migration]).to include('t.references :product, null: false, index: true, foreign_key: false')
    end

    it 'preserves polymorphic: true on polymorphic references' do
      result = run_generator(['CustomField', 'resource:references{polymorphic}'])

      expect(result[:migration]).to include('polymorphic: true')
    end

    it 'adds a deleted_at column + index when --paranoid is set' do
      result = run_generator(['Brand', 'name:string', '--paranoid'])

      expect(result[:migration]).to include('t.datetime :deleted_at')
      expect(result[:migration]).to include('add_index :spree_brands, :deleted_at')
    end

    it 'adds a store reference by default' do
      result = run_generator(['Brand', 'name:string'])

      expect(result[:migration]).to include('t.references :store, null: false, index: true, foreign_key: false')
    end

    it 'omits the store reference when --no-store-scoped is set' do
      result = run_generator(['Country', 'name:string', '--no-store-scoped'])

      expect(result[:migration]).not_to include('t.references :store')
    end

    it 'scopes a unique index to the store so two stores can reuse a value' do
      result = run_generator(['Brand', 'slug:string:uniq'])

      expect(result[:migration]).to include('add_index :spree_brands, [:store_id, :slug], unique: true')
    end

    it 'adds a plain unique index for :uniq fields when not store-scoped' do
      result = run_generator(['Country', 'iso:string:uniq', '--no-store-scoped'])

      expect(result[:migration]).to include('add_index :spree_countries, :iso, unique: true')
    end

    it 'does not add a foreign key constraint anywhere' do
      result = run_generator(['Variant', 'product:references', 'name:string'])

      expect(result[:migration]).not_to match(/foreign_key:\s*true/)
      expect(result[:migration]).not_to include('add_foreign_key')
    end
  end
end
