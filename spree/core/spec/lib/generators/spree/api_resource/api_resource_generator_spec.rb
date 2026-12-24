require 'spec_helper'
require 'fileutils'
require 'rails/generators'
require 'generators/spree/api_resource/api_resource_generator'

RSpec.describe Spree::ApiResourceGenerator, type: :generator do
  let(:destination) { File.expand_path('../../../../../tmp/api_resource_generator_test', __dir__) }

  before do
    FileUtils.rm_rf(destination)
    FileUtils.mkdir_p(destination)
  end

  after do
    FileUtils.rm_rf(destination)
  end

  def run_generator(argv)
    described_class.start(argv + ['--skip-routes', '--skip-specs', '--force', '--migration'], destination_root: destination)

    {
      model: read_first(File.join(destination, 'app/models/spree/*.rb')),
      migration: read_first(File.join(destination, 'db/migrate/*.rb')),
      store_controller: read_at(File.join(destination, 'app/controllers/spree/api/v3/store')),
      admin_controller: read_at(File.join(destination, 'app/controllers/spree/api/v3/admin')),
      store_serializer: read_first(File.join(destination, 'app/serializers/spree/api/v3/*_serializer.rb')),
      admin_serializer: read_first(File.join(destination, 'app/serializers/spree/api/v3/admin/*_serializer.rb'))
    }
  end

  def read_first(glob)
    path = Dir[glob].find { |p| File.file?(p) }
    path && File.read(path)
  end

  def read_at(dir)
    path = Dir[File.join(dir, '*.rb')].first
    path && File.read(path)
  end

  describe 'inherits Spree::ModelGenerator behavior' do
    it 'generates the model with has_prefix_id and Spree.base_class' do
      result = run_generator(['Brand', 'name:string'])

      expect(result[:model]).to include('class Brand < Spree.base_class')
      expect(result[:model]).to include('has_prefix_id :brand')
    end

    it 'prints the prefix the model declares, including on a re-run' do
      expect { run_generator(['SizeGuide', 'name:string']) }.to output(/Prefixed ID:  sizeguide_x/).to_stdout

      FileUtils.rm_rf(destination)
      run_generator(['SizeGuide', 'name:string', '--id-prefix=sg'])
      expect { run_generator(['SizeGuide', 'name:string']) }.to output(/Prefixed ID:  sg_x/).to_stdout
    end

    it 'reads a quoted or parenthesised prefix on a re-run, and skips a commented-out one' do
      run_generator(['SizeGuide', 'name:string'])
      model_path = File.join(destination, 'app/models/spree/size_guide.rb')
      File.write(model_path, File.read(model_path).sub('has_prefix_id :sizeguide', "# has_prefix_id :old\n    has_prefix_id('sg')"))

      expect { run_generator(['SizeGuide', 'name:string']) }.to output(/Prefixed ID:  sg_x/).to_stdout
    end

    it 'generates the migration with null: false + foreign_key: false on references' do
      result = run_generator(['Variant', 'product:references', 'name:string'])

      expect(result[:migration]).to include('t.string :name, null: false')
      expect(result[:migration]).to include('t.references :product, null: false, index: true, foreign_key: false')
    end

    it 'respects Spree.customer_class for user references' do
      result = run_generator(['UserBrand', 'user:references', 'name:string'])

      expect(result[:model]).to include('belongs_to :user, class_name: "::#{Spree.customer_class}"')
    end

    it 'checks model_existed_before_run against destination_root, not process cwd' do
      # Regression: the snapshot used a relative path so the gem's own
      # app/models/spree/<name>.rb was treated as existing in the user's app.
      result = run_generator(['Variant', 'product:references', 'name:string'])

      expect(result[:model]).to include('class Variant < Spree.base_class')
      expect(result[:migration]).to include('create_table :spree_variants')
    end
  end

  describe 'API controllers' do
    it 'generates a Store controller emitting a literal serializer class' do
      result = run_generator(['Brand', 'name:string'])

      expect(result[:store_controller]).to include('Spree::Api::V3::BrandSerializer')
      expect(result[:store_controller]).not_to include('Spree.api.brand_serializer')
    end

    it 'generates an Admin controller emitting a literal admin serializer class' do
      result = run_generator(['Brand', 'name:string'])

      expect(result[:admin_controller]).to include('Spree::Api::V3::Admin::BrandSerializer')
      expect(result[:admin_controller]).not_to include('Spree.api.admin_brand_serializer')
    end

    it 'skips Store generation when --no-store is set' do
      run_generator(['Brand', 'name:string', '--no-store'])

      expect(Dir[File.join(destination, 'app/controllers/spree/api/v3/store/*')]).to be_empty
    end

    it 'skips Admin generation when --no-admin is set' do
      run_generator(['Brand', 'name:string', '--no-admin'])

      expect(Dir[File.join(destination, 'app/controllers/spree/api/v3/admin/*')]).to be_empty
    end

    # Overriding permitted_params would drop the attributes extensions add
    # through Spree::Brand.additional_permitted_attributes; request_params
    # feeds resource_permitted_attributes, which keeps them.
    it 'declares writable attributes with request_params on the Admin controller' do
      result = run_generator(['Brand', 'name:string', 'active:boolean', 'price:decimal', 'launched_on:date'])

      expect(result[:admin_controller]).to include('request_params :brand do |body|')
      expect(result[:admin_controller]).to include('body.attribute :name, :string')
      expect(result[:admin_controller]).to include('body.attribute :active, :boolean')
      expect(result[:admin_controller]).to include('body.attribute :price, :decimal')
      expect(result[:admin_controller]).to include('body.attribute :launched_on, :date, required: true, on: :create')
      # The model validates the presence of every attribute but booleans.
      expect(result[:admin_controller]).to include('body.attribute :name, :string, required: true, on: :create')
      expect(result[:admin_controller]).to include("body.attribute :active, :boolean\n")
      expect(result[:admin_controller]).not_to include('resource_permitted_attributes')
      expect(result[:admin_controller]).not_to include('permitted_params')
    end

    it 'declares writable attributes on the Store controller only when --writable is set' do
      read_only = run_generator(['Brand', 'name:string'])
      expect(read_only[:store_controller]).not_to include('request_params')

      FileUtils.rm_rf(destination)
      FileUtils.mkdir_p(destination)
      writable = run_generator(['Brand', 'name:string', '--writable'])
      expect(writable[:store_controller]).to include('request_params :brand do |body|')
      expect(writable[:store_controller]).not_to include('permitted_params')
    end
  end

  describe 'integration spec' do
    it 'documents the Admin endpoints for openapi/admin.yaml' do
      described_class.start(['Brand', 'name:string', '--skip-routes', '--force', '--migration'], destination_root: destination)
      spec = File.read(File.join(destination, 'spec/integration/admin/brands_spec.rb'))

      expect(spec).to include("RSpec.describe 'Brands Admin API', type: :request, swagger_doc: 'openapi/admin.yaml'")
      expect(spec).to include("admin_operation :read, :brands")
      expect(spec).to include('filter_parameters_for')
      expect(spec.scan('request_body_for').size).to eq(2)
      expect(spec.scan("let(:body) { { name: 'Name 2' } }").size).to eq(2)
    end

    it 'is skipped with the other specs' do
      run_generator(['Brand', 'name:string'])

      expect(File).not_to exist(File.join(destination, 'spec/integration/admin/brands_spec.rb'))
    end
  end

  describe 'permissions' do
    let(:initializer_path) { File.join(destination, 'config/initializers/spree.rb') }
    let(:locale_path) { File.join(destination, 'config/locales/spree_brands.en.yml') }

    it 'registers the scope the Admin controller declares' do
      result = run_generator(['Brand', 'name:string'])

      expect(result[:admin_controller]).to include('scoped_resource :brands')
      expect(File.read(initializer_path)).to include(
        'Spree.permissions.register_scope(:brands, group: :catalog, resources: -> { [Spree::Brand] })'
      )
    end

    it 'appends to an existing initializer once, however often it re-runs' do
      FileUtils.mkdir_p(File.dirname(initializer_path))
      File.write(initializer_path, "Spree.customer_class = 'Spree::Customer'\n")

      2.times { run_generator(['Brand', 'name:string']) }

      content = File.read(initializer_path)
      expect(content).to start_with("Spree.customer_class = 'Spree::Customer'\n")
      expect(content.scan('register_scope(:brands,').size).to eq(1)
    end

    it 'places the scope in the group passed with --permission-group' do
      run_generator(['Brand', 'name:string', '--permission-group', 'settings'])

      expect(File.read(initializer_path)).to include('register_scope(:brands, group: :settings,')
    end

    it 'rejects a group that is not an identifier' do
      expect {
        described_class.new(['Brand', 'name:string'], { permission_group: 'catalog; system("x")' }, destination_root: destination).permission_group
      }.to raise_error(Thor::Error, /--permission-group/)
    end

    it 'labels the permission for the role editor, and leaves an edited label alone on re-run' do
      run_generator(['Brand', 'name:string'])
      expect(YAML.load_file(locale_path).dig('en', 'spree', 'permissions_catalog', 'resources', 'brands', 'label')).to eq('Brands')

      File.write(locale_path, File.read(locale_path).sub('label: Brands', 'label: Our brands'))
      run_generator(['Brand', 'name:string'])
      expect(File.read(locale_path)).to include('label: Our brands')
    end

    it 'registers nothing without an Admin controller' do
      run_generator(['Brand', 'name:string', '--no-admin'])

      expect(File.exist?(initializer_path)).to be(false)
      expect(File.exist?(locale_path)).to be(false)
    end
  end

  describe 'the records of the specs' do
    def generate_spec(argv)
      described_class.start(argv + ['--skip-routes', '--force', '--migration'], destination_root: destination)
      read_first(File.join(destination, 'spec/controllers/spree/api/v3/admin/*_spec.rb'))
    end

    it 'creates the record with create! and writes no factory' do
      spec = generate_spec(['Brand', 'name:string', 'active:boolean'])

      expect(spec).to include(<<~RUBY.indent(2))
        let!(:brand) do
          Spree::Brand.create!(
            store: store,
            name: 'Name 1',
            active: true
          )
        end
      RUBY
      expect(spec).not_to include('use_record_fixtures')
      expect(Dir[File.join(destination, 'spec/**/*factor*')]).to be_empty
    end

    it "takes references to Spree's models from its fixtures, loading only what they need" do
      spec = generate_spec(['Gift', 'product:references', 'user:references'])

      expect(spec).to include("require 'spree/testing_support/record_fixtures'\n")
      expect(spec).to include("  use_record_fixtures :catalog\n")
      expect(spec).to include('product: spree_products(:shirt)', 'user: spree_customers(:jane)')

      FileUtils.rm_rf(destination)
      expect(generate_spec(['Gift', 'product:references', 'order:references'])).to include("  use_record_fixtures\n")
    end

    it 'names the references it has no record for' do
      spec = generate_spec(['Tag', 'name:string', 'maker:references', 'taggable:references{polymorphic}'])

      expect(spec).to include('# Add `maker:` with a saved record of Spree::Maker.')
      expect(spec).to include("# Add `taggable:` with a saved record.\n")
    end

    it 'sends decimal attributes as decimal strings' do
      expect(generate_spec(['Brand', 'price:decimal'])).to include("let(:create_params) { { price: '2.00' } }")
    end
  end

  describe 'serializers' do
    it 'generates Store and Admin serializers (Admin inherits Store)' do
      result = run_generator(['Brand', 'name:string'])

      expect(result[:store_serializer]).to include('class BrandSerializer')
      expect(result[:admin_serializer]).to include('< V3::BrandSerializer')
    end

    it 'typelizes decimal columns as :string (oj_rails serializes BigDecimal as a JSON string)' do
      result = run_generator(['Brand', 'name:string', 'price:decimal', 'rank:integer', 'active:boolean'])

      expect(result[:store_serializer]).to include('typelize price: :string, rank: :number, active: :boolean')
    end

    it 'does not redeclare :id in the Store serializer (BaseSerializer already defines it as the prefixed ID)' do
      result = run_generator(['Brand', 'name:string', 'active:boolean'])

      expect(result[:store_serializer]).to match(/^\s*attributes :name, :active$/)
      expect(result[:store_serializer]).not_to include(':id,')
    end
  end
end
