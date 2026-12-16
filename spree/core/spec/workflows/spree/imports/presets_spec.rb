require 'spec_helper'

RSpec.describe 'Import presets' do
  let(:store) { Spree::Store.default }

  let(:acme_preset) do
    Class.new(Spree::ImportPreset) do
      self.key = 'acme'
      self.import_type = 'Spree::Imports::Customers'

      def self.detect(headers) = headers.include?('E-mail Address') ? 10 : 0
      def self.columns = { 'email' => ['E-mail Address'], 'first_name' => %w[Given Forename] }

      def self.options
        [{ name: 'region', type: :select, choices: %w[eu us], required: true, default: 'eu' }]
      end

      def transform(attributes, raw_row)
        attributes.merge('tags' => [attributes['tags'], "acme-#{options['region']}", raw_row['Loyalty']].compact_blank.join(','))
      end
    end
  end

  let(:other_preset) do
    Class.new(Spree::ImportPreset) do
      self.key = 'other'
      self.import_type = 'Spree::Imports::Customers'

      def self.detect(headers) = headers.include?('E-mail Address') ? 3 : 0
    end
  end

  around do |example|
    original = Spree.import_presets
    Spree.import_presets = [other_preset, acme_preset]
    example.run
  ensure
    Spree.import_presets = original
  end

  def customer_import(csv, **attributes)
    import = build(:customer_import, store: store, **attributes)
    import.save!
    import.attachment.attach(io: StringIO.new(csv), filename: 'customers.csv', content_type: 'text/csv')
    import
  end

  let(:acme_csv) { "E-mail Address,Given,Forename,First Name,Tags,Loyalty\nann@example.com,Ann,Annie,A.,vip,gold\n" }

  describe Spree::ImportPreset do
    it 'detects the highest-scoring preset of the type' do
      expect(described_class.detect_for('Spree::Imports::Customers', ['E-mail Address'])).to eq(acme_preset)
      expect(described_class.detect_for('Spree::Imports::Customers', ['Email'])).to be_nil
      expect(described_class.detect_for('Spree::Imports::Products', ['E-mail Address'])).to be_nil
    end
  end

  describe Spree::Imports::StartMapping do
    it 'detects the preset, maps its aliases before exact names and fills option defaults' do
      import = customer_import(acme_csv)

      Spree.import_start_mapping_workflow.call(import: import)
      import.reload

      expect(import.preset).to eq('acme')
      expect(import.options).to eq('region' => 'eu')
      mapped = import.mappings.mapped.to_h { |mapping| [mapping.schema_field, mapping.file_column] }
      expect(mapped).to include('email' => 'E-mail Address', 'first_name' => 'Given', 'tags' => 'Tags')
    end

    it 'turns notifying integrations off for a preset, unless the caller set it' do
      detected = customer_import(acme_csv)
      Spree.import_start_mapping_workflow.call(import: detected)
      expect(detected.reload.preferred_skip_events).to be(true)

      chosen = customer_import(acme_csv, skip_events: false)
      Spree.import_start_mapping_workflow.call(import: chosen)
      expect(chosen.reload.preferred_skip_events).to be(false)

      plain = customer_import("email\nann@example.com\n")
      Spree.import_start_mapping_workflow.call(import: plain)
      expect(plain.reload.preferred_skip_events).to be(false)
    end

    it "leaves notifying integrations on for a seller's import" do
      import = customer_import(acme_csv, seller: create(:seller, store: store))

      Spree.import_start_mapping_workflow.call(import: import)

      expect(import.reload.preset).to eq('acme')
      expect(import.preferred_skip_events).to be(false)
    end

    it "does not pick a preset for a seller's file when it asks for an option with no default" do
      allow(acme_preset).to receive(:options).and_return([{ name: 'region', type: :select, choices: %w[eu us], required: true }])
      import = customer_import(acme_csv, seller: create(:seller, store: store))

      Spree.import_start_mapping_workflow.call(import: import)

      expect(import.reload.preset).to eq('other')
    end

    it 'ignores a blank header cell' do
      import = customer_import("E-mail Address,,Given\nann@example.com,x,Ann\n")

      Spree.import_start_mapping_workflow.call(import: import)

      expect(import.reload.csv_headers).to eq(['E-mail Address', 'Given'])
    end

    it 'keeps a preset the caller named' do
      import = customer_import(acme_csv, preset: 'other')

      Spree.import_start_mapping_workflow.call(import: import)

      expect(import.reload.preset).to eq('other')
    end

    it 'starts the file scan' do
      import = customer_import(acme_csv)

      expect { Spree.import_start_mapping_workflow.call(import: import) }.to have_enqueued_job(Spree::Imports::ScanJob)
      expect(import.reload.scan['status']).to eq('running')
    end

    context 'with an earlier import of the same file layout' do
      let!(:previous) do
        customer_import(acme_csv).tap do |import|
          Spree.import_start_mapping_workflow.call(import: import)
          import.mappings.find_by(schema_field: 'first_name').update!(file_column: 'Forename')
          import.mappings.find_by(schema_field: 'tags').update!(file_column: nil)
          import.update!(status: 'completed', options: { 'region' => 'us' })
        end
      end

      it "starts from that import's mapping and options, including columns left out" do
        import = customer_import(acme_csv)

        Spree.import_start_mapping_workflow.call(import: import)
        import.reload

        expect(import.previous_import).to eq(previous)
        expect(import.options).to eq('region' => 'us')
        expect(import.mappings.find_by(schema_field: 'first_name').file_column).to eq('Forename')
        expect(import.mappings.find_by(schema_field: 'tags').file_column).to be_nil
      end

      it 'starts an option declared not to carry over from its default' do
        allow(acme_preset).to receive(:options).
          and_return([{ name: 'region', type: :select, choices: %w[eu us], required: true, default: 'eu', carry_over: false }])
        import = customer_import(acme_csv)

        Spree.import_start_mapping_workflow.call(import: import)

        expect(import.reload.options).to eq('region' => 'eu')
      end

      it 'leaves a field unmapped that the preset rules out for this import' do
        allow(acme_preset).to receive(:unavailable_fields).and_return(['first_name'])
        import = customer_import(acme_csv)

        Spree.import_start_mapping_workflow.call(import: import)

        expect(import.reload.mappings.find_by(schema_field: 'first_name').file_column).to be_nil
      end

      it 'ignores it when the headers differ' do
        import = customer_import("E-mail Address,Given\nann@example.com,Ann\n")

        Spree.import_start_mapping_workflow.call(import: import)
        import.reload

        expect(import.previous_import).to be_nil
        expect(import.mappings.find_by(schema_field: 'first_name').file_column).to eq('Given')
      end
    end
  end

  describe Spree::Imports::UpdateMapping do
    let!(:import) { customer_import(acme_csv).tap { |import| Spree.import_start_mapping_workflow.call(import: import) } }

    it 'guesses the mapping again when the preset is cleared' do
      result = described_class.call(import: import, attributes: { preset: '' })

      expect(result).to be_success
      import.reload
      expect(import.preset).to be_nil
      expect(import.options).to eq({})
      expect(import.preferred_skip_events).to be(false)
      expect(import.mappings.find_by(schema_field: 'first_name').file_column).to eq('First Name')
      expect(import.mappings.find_by(schema_field: 'email').file_column).to be_nil
    end

    it 'saves options, switches and mappings and scans again' do
      expect do
        described_class.call(import: import, attributes: {
          options: { region: 'us' }, update_existing: false, skip_events: false,
          mappings: [{ schema_field: 'first_name', file_column: 'Forename' }]
        })
      end.to have_enqueued_job(Spree::Imports::ScanJob)

      import.reload
      expect(import.option('region')).to eq('us')
      expect(import.preferred_update_existing).to be(false)
      expect(import.preferred_skip_events).to be(false)
      expect(import.mappings.find_by(schema_field: 'first_name').file_column).to eq('Forename')
    end

    it 'swaps two columns between fields' do
      swap = [{ schema_field: 'first_name', file_column: 'Tags' }, { schema_field: 'tags', file_column: 'Given' }]
      result = described_class.call(import: import, attributes: { mappings: swap })

      expect(result).to be_success
      expect(import.mappings.find_by(schema_field: 'first_name').file_column).to eq('Tags')
      expect(import.mappings.find_by(schema_field: 'tags').file_column).to eq('Given')
    end

    it 'keeps the last column given for a field named twice' do
      twice = [{ schema_field: 'first_name', file_column: 'Tags' }, { schema_field: 'first_name', file_column: 'Given' }]
      result = described_class.call(import: import, attributes: { mappings: twice })

      expect(result).to be_success
      expect(import.mappings.find_by(schema_field: 'first_name').file_column).to eq('Given')
    end

    it 'refuses a column for a field the preset rules out for this import' do
      allow(acme_preset).to receive(:unavailable_fields).and_return(['first_name'])

      result = described_class.call(import: import, attributes: { mappings: [{ schema_field: 'first_name', file_column: 'Forename' }] })

      expect(result).not_to be_success
      expect(import.errors.full_messages.first).to include('cannot be imported from this file format')
      expect(import.mappings.find_by(schema_field: 'first_name').reload.file_column).not_to eq('Forename')
    end

    it 'refuses a column the file does not have' do
      result = described_class.call(import: import, attributes: { mappings: [{ schema_field: 'first_name', file_column: 'Nope' }] })

      expect(result).not_to be_success
      expect(import.errors.full_messages).to include('The file has no column named Nope.')
      expect(import.mappings.find_by(schema_field: 'first_name').reload.file_column).to eq('Given')
    end

    it 'refuses an option value outside its choices' do
      result = described_class.call(import: import, attributes: { options: { region: 'mars' } })

      expect(result).not_to be_success
      expect(import.errors[:options]).to be_present
    end

    it 'refuses an unknown preset' do
      result = described_class.call(import: import, attributes: { preset: 'nope' })

      expect(result).not_to be_success
      expect(import.errors[:preset]).to be_present
    end

    it 'refuses an import that is no longer being mapped' do
      import.update!(status: 'completed')

      expect(described_class.call(import: import, attributes: { update_existing: false })).not_to be_success
    end
  end

  describe 'processing rows' do
    let(:import) do
      customer_import(acme_csv).tap do |import|
        Spree.import_start_mapping_workflow.call(import: import)
        import.reload
      end
    end

    def process(import, data)
      row = create(:import_row, import: import, row_number: import.rows.count + 1, data: data.to_json)
      row.process!
      row
    end

    it "runs the preset's transform before the row processor reads the row" do
      row = process(import, { 'E-mail Address' => 'ann@example.com', 'Given' => 'Ann', 'Tags' => 'vip', 'Loyalty' => 'gold' })

      expect(row.status).to eq('completed')
      expect(row.item.tag_list).to contain_exactly('vip', 'acme-eu', 'gold')
    end

    it 'skips a customer that already existed when updating existing records is off' do
      create(:user, email: 'ann@example.com', first_name: 'Annabel', created_at: 1.day.ago)
      import.update!(update_existing: false)

      row = process(import, { 'E-mail Address' => 'ann@example.com', 'Given' => 'Ann' })

      expect(row.status).to eq('skipped')
      expect(row.validation_errors).to eq(I18n.t('spree.import_row_skipped_existing'))
      expect(Spree.customer_class.find_by(email: 'ann@example.com').first_name).to eq('Annabel')
    end

    it 'skips a customer created after the import was uploaded, but not one this import wrote' do
      import.update!(update_existing: false)
      create(:user, email: 'late@example.com', first_name: 'Late')

      late = process(import, { 'E-mail Address' => 'late@example.com', 'Given' => 'Changed' })
      first = process(import, { 'E-mail Address' => 'new@example.com', 'Given' => 'New' })
      again = process(import, { 'E-mail Address' => 'new@example.com', 'Given' => 'Again' })

      expect([late.status, first.status, again.status]).to eq(%w[skipped completed completed])
      expect(Spree.customer_class.find_by(email: 'new@example.com').first_name).to eq('Again')
    end
  end

  describe Spree::Imports::CompleteMapping do
    it 'refuses while a required option is unset' do
      import = customer_import(acme_csv)
      Spree.import_start_mapping_workflow.call(import: import)
      import.reload.update_columns(preferences: import.preferences.merge(options: {}))

      allow_any_instance_of(Spree::Import).to receive(:available_options).and_return(
        [{ name: 'region', type: :select, choices: %w[eu us], required: true, default: nil }]
      )

      result = described_class.call(import: import.reload)
      expect(result.error.value).to eq(:import_options_missing)
    end
  end
end
