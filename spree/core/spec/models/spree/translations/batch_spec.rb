require 'spec_helper'

RSpec.describe Spree::Translations::Batch do
  use_record_fixtures

  let(:store) { @default_store }
  let!(:option_type) do
    store.default_market.update!(supported_locales: 'en,de,fr')
    store.reload
    Spree::OptionType.create!(name: 'size', label: 'Size', store: store)
  end
  let!(:option_value) { Spree::OptionValue.create!(name: 'small', label: 'Small', option_type: option_type) }

  before do
    allow(Spree::Current).to receive(:store).and_return(store)
  end

  def entry(type, record, values)
    { resource_type: type, resource_id: record.prefixed_id, values: values }
  end

  describe '#process!' do
    it 'upserts every entry and returns the written records' do
      batch = described_class.new([
        entry('option_type', option_type, 'de' => { 'label' => 'Größe' }),
        entry('option_value', option_value, 'de' => { 'label' => 'Klein' })
      ])

      records = batch.process!

      expect(records).to contain_exactly(option_type, option_value)
      Mobility.with_locale(:de) do
        expect(option_type.reload.label).to eq('Größe')
        expect(option_value.reload.label).to eq('Klein')
      end
    end

    it 'is atomic: an invalid entry rolls back earlier writes' do
      batch = described_class.new([
        entry('option_type', option_type, 'de' => { 'label' => 'Größe' }),
        # unsupported locale → raises, must roll back the option_type write
        entry('option_value', option_value, 'es' => { 'label' => 'Pequeño' })
      ])

      expect { batch.process! }.to raise_error(described_class::EntryError) { |e| expect(e.index).to eq(1) }
      # The de write rolled back — no German translation persisted.
      Mobility.with_locale(:de) { expect(option_type.reload.label(fallback: false)).to be_nil }
      expect(option_type.label).to eq('Size')
    end

    it 'raises EntryError with the index for an unknown resource type' do
      batch = described_class.new([{ resource_type: 'unicorn', resource_id: 'u_1', values: {} }])

      expect { batch.process! }.to raise_error(described_class::EntryError) { |e| expect(e.index).to eq(0) }
    end

    it 'raises EntryError for a record missing in the current store' do
      batch = described_class.new([{ resource_type: 'option_type', resource_id: 'opt_NotReal', values: {} }])

      expect { batch.process! }.to raise_error(described_class::EntryError)
    end

    # Neither a store nor an option value can be found through a `stores` or
    # `option_values` association, so both have to be narrowed explicitly.
    it "raises EntryError for another store's store or option value" do
      other_store = spree_stores(:other)
      foreign_value = Spree::OptionValue.create!(
        name: 'option-value-2',
        label: 'Option Value 2',
        option_type: Spree::OptionType.create!(name: 'option-type-2', label: 'Option Type 2', store: other_store)
      )

      [entry('store', other_store, 'de' => { 'name' => 'X' }),
       entry('option_value', foreign_value, 'de' => { 'label' => 'X' })].each do |foreign|
        expect { described_class.new([foreign], store: store).process! }.to raise_error(described_class::EntryError)
      end
    end

    it 'raises EmptyError when there are no entries' do
      expect { described_class.new([]).process! }.to raise_error(described_class::EmptyError)
    end

    it 'yields each resolved record before writing so the caller can authorize' do
      batch = described_class.new([entry('option_type', option_type, 'de' => { 'label' => 'Größe' })])

      expect { |b| batch.process!(&b) }.to yield_with_args(option_type)
    end
  end

  describe '#required_scopes' do
    # Named by each resource, not derived from the type: an option type is
    # guarded by `write_products`, so a derived `write_option_types` was a
    # permission nothing could hold and the API could not check — which let a
    # read-only grant rewrite translations.
    it 'returns the permission each resource actually declares' do
      batch = described_class.new([
        entry('option_type', option_type, {}),
        entry('option_value', option_value, {}),
        entry('option_type', option_type, {})
      ])

      expect(batch.required_scopes).to contain_exactly('write_products')
    end

    it 'names a permission the catalog knows, for every translatable resource' do
      unknown = Spree.translatable_resources.filter_map(&:translation_write_permission).uniq.
                reject { |key| Spree.permissions.key?(key) }

      expect(unknown).to be_empty
    end
  end
end
