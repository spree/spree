# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::CustomFieldFilterable do
  use_record_fixtures

  let(:store) { @default_store }

  let!(:product_1) { spree_products(:shirt).tap { |product| product.update!(name: 'Blue Shirt') } }
  let!(:product_2) { spree_products(:cap).tap { |product| product.update!(name: 'Red Pants') } }
  let!(:product_3) { spree_products(:belt).tap { |product| product.update!(name: 'Blue Jacket') } }

  # Only these three, of all the products there are.
  let(:products) { Spree::Product.where(id: [product_1, product_2, product_3]) }

  let!(:material) do
    Spree::CustomFieldDefinition.create!(
      resource_type: 'Spree::Product',
      storefront_visible: true,
      field_type: 'Spree::CustomFields::ShortText',
      label: 'Title',
      searchable: true,
      namespace: 'custom',
      key: 'material'
    )
  end
  let!(:weight) do
    Spree::CustomFieldDefinition.create!(
      resource_type: 'Spree::Product',
      storefront_visible: true,
      field_type: 'Spree::CustomFields::Number',
      label: 'Priority',
      sortable: true,
      namespace: 'custom',
      key: 'weight'
    )
  end

  before do
    product_1.set_custom_field(material, 'Wool-Blend')
    product_2.set_custom_field(material, 'cotton')
    product_1.set_custom_field(weight, '10')
    product_2.set_custom_field(weight, '2')
    product_3.set_custom_field(weight, '3.5')
  end

  def schema
    Spree::SearchProvider::CustomFieldSchema.new(store)
  end

  def filter(filters)
    scope, remaining = products.with_custom_field_filters(filters, schema: schema)
    [scope.to_a, remaining]
  end

  describe '.with_custom_field_filters' do
    it 'returns the untouched scope and filters when no cf_* keys are present' do
      scope, remaining = products.with_custom_field_filters({ 'name_cont' => 'Blue' }, schema: schema)

      expect(scope.to_a).to match_array([product_1, product_2, product_3])
      expect(remaining).to eq('name_cont' => 'Blue')
    end

    it 'consumes cf_* keys and leaves the rest for Ransack' do
      _, remaining = filter({'cf_custom_material_eq' => 'cotton', 'name_cont' => 'Blue'})

      expect(remaining).to eq('name_cont' => 'Blue')
    end

    it 'matches substrings with cont' do
      expect(filter({'cf_custom_material_cont' => 'Wool'}).first).to contain_exactly(product_1)
    end

    # `cont` case-sensitivity is adapter-dependent (SQLite/MySQL fold ASCII,
    # PostgreSQL does not); `i_cont` must fold everywhere.
    it 'ignores case with i_cont' do
      expect(filter({'cf_custom_material_i_cont' => 'WOOL'}).first).to contain_exactly(product_1)
    end

    it 'filters text values with eq, not_eq, start and end' do
      expect(filter({'cf_custom_material_eq' => 'cotton'}).first).to contain_exactly(product_2)
      expect(filter({'cf_custom_material_not_eq' => 'cotton'}).first).to contain_exactly(product_1)
      expect(filter({'cf_custom_material_start' => 'Wool'}).first).to contain_exactly(product_1)
      expect(filter({'cf_custom_material_end' => 'Blend'}).first).to contain_exactly(product_1)
    end

    it 'filters numerically rather than lexicographically' do
      expect(filter({'cf_custom_weight_gteq' => '3'}).first).to contain_exactly(product_1, product_3)
      expect(filter({'cf_custom_weight_lt' => '3'}).first).to contain_exactly(product_2)
    end

    it 'filters with present and blank' do
      expect(filter({'cf_custom_material_present' => '1'}).first).to contain_exactly(product_1, product_2)
      expect(filter({'cf_custom_material_blank' => '1'}).first).to contain_exactly(product_3)
    end

    it 'composes multiple custom_field predicates' do
      products, = filter({'cf_custom_material_present' => '1', 'cf_custom_weight_gteq' => '5'})

      expect(products).to contain_exactly(product_1)
    end

    it 'drops unusable predicates instead of raising' do
      expect(filter({'cf_custom_weight_gteq' => 'abc'}).first).to match_array([product_1, product_2, product_3])
      expect(filter({'cf_bogus_field_eq' => 'x'}).first).to match_array([product_1, product_2, product_3])
    end

    it 'leaves keys whose predicate the field type does not support for Ransack' do
      _, remaining = Spree::Product.with_custom_field_filters({'cf_custom_weight_cont' => 'abc'}, schema: schema)

      expect(remaining).to eq('cf_custom_weight_cont' => 'abc')
    end

    # The schema hits the DB, so a filter hash with no cf_* keys must not pay for it.
    it 'does not read the schema when no cf_* key is present' do
      untouched = Spree::SearchProvider::CustomFieldSchema.new(store)
      expect(untouched).not_to receive(:parse_filter)

      Spree::Product.with_custom_field_filters({'name_cont' => 'Blue'}, schema: untouched)
    end
  end

  describe '.custom_field_value_expression' do
    let(:connection) { Spree::Product.connection }
    # Identifier quoting differs per adapter (backticks on MySQL, double
    # quotes elsewhere), so build the expected column reference from the
    # connection rather than hardcoding either form.
    let(:quoted_column) do
      "#{connection.quote_table_name(Spree::CustomField.table_name)}.#{connection.quote_column_name('value')}"
    end

    def to_sql(node)
      connection.visitor.compile(node, Arel::Collectors::SQLString.new)
    end

    it 'casts numeric custom_fields for the current adapter' do
      expression = Spree::Product.custom_field_value_expression(Spree::CustomField.arel_table[:value], 'number')

      # PostgreSQL renders `CAST(x AS numeric)`, MySQL `CAST(x AS DECIMAL(30, 10))`,
      # SQLite `CAST(x AS REAL)` — all wrap the column in a cast.
      expect(to_sql(expression)).to match(/\ACAST\(#{Regexp.escape(quoted_column)} AS .+\)\z/)
    end

    it 'leaves text custom_fields uncast' do
      expression = Spree::Product.custom_field_value_expression(Spree::CustomField.arel_table[:value], 'short_text')

      expect(to_sql(expression)).to eq(quoted_column)
    end
  end

  describe 'date and choice fields' do
    def create_choice_field(key, **rules)
      Spree::CustomFieldDefinition.create!(
        resource_type: 'Spree::Product',
        storefront_visible: true,
        field_type: 'Spree::CustomFields::Choice',
        label: 'Zone',
        searchable: true,
        namespace: 'custom',
        key: key,
        validations: { choices: %w[a b c].map { |value| { value: value, label: "Zone #{value.upcase}" } }, **rules }
      )
    end

    let!(:launch) do
      Spree::CustomFieldDefinition.create!(
        resource_type: 'Spree::Product',
        storefront_visible: true,
        field_type: 'Spree::CustomFields::DateTime',
        label: 'Pickup at',
        sortable: true,
        namespace: 'custom',
        key: 'launch'
      )
    end
    let!(:zone) { create_choice_field('zone') }
    let!(:zones) { create_choice_field('zones', multiple: true) }

    before do
      product_1.set_custom_field(launch, '2026-10-12T08:00:00Z')
      product_2.set_custom_field(launch, '2026-10-13T08:00:00Z')
      product_1.set_custom_field(zone, 'a')
      product_2.set_custom_field(zone, 'b')
      product_1.set_custom_field(zones, %w[a b])
      product_2.set_custom_field(zones, %w[c])
    end

    it 'compares dates after normalizing the filter value the way values are stored' do
      expect(filter({ 'cf_custom_launch_gteq' => '2026-10-13' }).first).to contain_exactly(product_2)
      expect(filter({ 'cf_custom_launch_lt' => '2026-10-12T10:00:00+02:00' }).first).to be_empty
      expect(filter({ 'cf_custom_launch_lteq' => '2026-10-12T10:00:00+02:00' }).first).to contain_exactly(product_1)
    end

    it 'reads a bound with a space between date and time, as the dashboard sends it' do
      expect(filter({ 'cf_custom_launch_lteq' => '2026-10-12 23:59:59.999999' }).first).to contain_exactly(product_1)
    end

    it 'compares a bare date against the whole day of a date-time field' do
      expect(filter({ 'cf_custom_launch_eq' => '2026-10-12' }).first).to contain_exactly(product_1)
      expect(filter({ 'cf_custom_launch_gt' => '2026-10-12' }).first).to contain_exactly(product_2)
      expect(filter({ 'cf_custom_launch_lteq' => '2026-10-12' }).first).to contain_exactly(product_1)
    end

    it 'drops a date filter it cannot read' do
      expect(filter({ 'cf_custom_launch_gt' => 'soon' }).first).to match_array([product_1, product_2, product_3])
    end

    it 'matches a single choice with eq, not_eq and in' do
      expect(filter({ 'cf_custom_zone_eq' => 'a' }).first).to contain_exactly(product_1)
      expect(filter({ 'cf_custom_zone_not_eq' => 'a' }).first).to contain_exactly(product_2)
      expect(filter({ 'cf_custom_zone_in' => %w[a b] }).first).to contain_exactly(product_1, product_2)
      expect(filter({ 'cf_custom_zone_not_in' => %w[a] }).first).to contain_exactly(product_2)
    end

    it 'matches a multiple choice when any of its values matches' do
      expect(filter({ 'cf_custom_zones_eq' => 'b' }).first).to contain_exactly(product_1)
      expect(filter({ 'cf_custom_zones_in' => %w[b c] }).first).to contain_exactly(product_1, product_2)
      expect(filter({ 'cf_custom_zones_not_eq' => 'a' }).first).to contain_exactly(product_2)
      expect(filter({ 'cf_custom_zones_not_in' => %w[a] }).first).to contain_exactly(product_2)
    end

    it 'matches a value written before the field allowed several choices' do
      product_3.set_custom_field(zone, 'c')
      zone.update!(validations: zone.validation_rules.merge('multiple' => true))

      expect(filter({ 'cf_custom_zone_eq' => 'c' }).first).to contain_exactly(product_3)
    end
  end
end
