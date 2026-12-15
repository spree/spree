require 'spec_helper'

RSpec.describe Spree::Imports::ProcessGroupJob, type: :job do
  let(:store) { @default_store }

  let!(:import) do
    create(:import, store: store, type: 'Spree::Imports::Products', status: :processing,
           processing_groups_count: 1, completed_groups_count: 0)
  end

  let!(:row) do
    create(:import_row, import: import, row_number: 1, status: :pending,
           data: { 'slug' => 'test-product', 'sku' => 'SKU1', 'name' => 'Test Product', 'price' => '9.99' }.to_json)
  end

  before do
    allow_any_instance_of(Spree::Import).to receive(:csv_headers).and_return(['slug', 'sku', 'name', 'price'])
    seed_import_mappings(import)
  end

  it 'sets Spree::Current.store from the import' do
    described_class.perform_now(import.id, [row.id])

    expect(Spree::Current.store).to eq(store)
  end

  it 'creates the product and completes the import' do
    expect {
      described_class.perform_now(import.id, [row.id])
    }.to change(Spree::Product, :count).by(1)

    row.reload
    expect(row.status).to eq('completed')
    expect(row.item).to be_a(Spree::Product)
    expect(row.item.name).to eq('Test Product')
    expect(row.item.sku).to eq('SKU1')

    import.reload
    expect(import.completed_groups_count).to eq(1)
    expect(import.status).to eq('completed')
  end

  context 'group-level events', events: true do
    before do
      Spree::Events.reset!
    end

    after do
      Spree::Events.reset!
    end

    it 'publishes one product event per group instead of per-record lifecycle noise' do
      published = Hash.new(0)
      %w[product.created product.updated variant.created price.created].each do |name|
        Spree::Events.subscribe(name, async: false) { published[name] += 1 }
      end
      Spree::Events.activate!

      described_class.perform_now(import.id, [row.id])

      expect(published['product.created']).to eq(1)
      expect(published['variant.created']).to eq(0)
      expect(published['price.created']).to eq(0)
      expect(published['product.updated']).to eq(0)
    end

    context 'when the import was created with skip_events' do
      before { import.update!(preferred_skip_events: true) }

      it 'suppresses the row-level product events' do
        published = Hash.new(0)
        %w[product.created product.updated].each do |name|
          Spree::Events.subscribe(name, async: false) { published[name] += 1 }
        end
        Spree::Events.activate!

        described_class.perform_now(import.id, [row.id])

        expect(published['product.created']).to eq(0)
        expect(published['product.updated']).to eq(0)
        # The rows still process — only their events are silenced.
        expect(row.reload.status).to eq('completed')
      end

      it 'still publishes the import lifecycle events' do
        published = Hash.new(0)
        Spree::Events.subscribe('import.completed', async: false) { published['import.completed'] += 1 }
        Spree::Events.activate!

        described_class.perform_now(import.id, [row.id])

        expect(published['import.completed']).to eq(1)
      end
    end

    it 'publishes product.updated when the product existed before this run' do
      described_class.perform_now(import.id, [row.id])
      row.reload.update_columns(status: 'pending')
      import.update_columns(status: 'processing', completed_groups_count: 0)

      published = Hash.new(0)
      %w[product.created product.updated].each do |name|
        Spree::Events.subscribe(name, async: false) { published[name] += 1 }
      end
      Spree::Events.activate!

      described_class.perform_now(import.id, [row.id])

      expect(published['product.created']).to eq(0)
      expect(published['product.updated']).to eq(1)
    end
  end

  it 'does not complete import when other groups still have pending rows' do
    # A second group's rows exist but haven't been processed yet; this group finishing
    # its own rows must not flip the import to completed.
    create(:import_row, import: import, row_number: 2, status: :pending,
           data: { 'slug' => 'other-product', 'sku' => 'SKU2', 'name' => 'Other', 'price' => '9.99' }.to_json)
    import.update_columns(processing_groups_count: 2)

    described_class.perform_now(import.id, [row.id])

    import.reload
    expect(import.completed_groups_count).to eq(1)
    expect(import.status).to eq('processing')
  end

  context 'when a row fails' do
    before do
      allow_any_instance_of(Spree::Imports::RowProcessors::ProductVariant).to receive(:process!).and_raise(StandardError, 'something went wrong')
    end

    it 'marks the row as failed and continues' do
      described_class.perform_now(import.id, [row.id])

      row.reload
      expect(row.status).to eq('failed')
      expect(row.validation_errors).to eq('something went wrong')

      # Import still completes (single group)
      expect(import.reload.status).to eq('completed')
    end
  end

  context 'when a row in the passed batch is already completed (job retry)' do
    # Simulates a Sidekiq retry of the group job where some rows finished on the
    # prior attempt — those must not be reprocessed and duplicate side effects.
    let!(:completed_row) do
      create(:import_row, import: import, row_number: 2, status: :completed,
             data: { 'slug' => 'already-done', 'sku' => 'DONE', 'name' => 'Already Done', 'price' => '1.00' }.to_json)
    end

    it 'reprocesses pending/failed rows and skips the completed row' do
      expect {
        described_class.perform_now(import.id, [row.id, completed_row.id])
      }.to change(Spree::Product, :count).by(1) # only the pending row creates a product; completed row is skipped

      expect(row.reload.status).to eq('completed')
      expect(completed_row.reload.status).to eq('completed')
    end
  end

  context 'when the job is retried after all its rows already finished' do
    # Status guard must prevent re-completing an import that finished on the prior
    # attempt — otherwise a transient failure inside check_import_completion's
    # post-increment side effects would emit duplicate complete! transitions on retry.
    before do
      row.update_columns(status: 'completed')
      import.update_columns(status: 'completed', completed_groups_count: 1, processing_groups_count: 1)
    end

    it 'is a no-op for completed imports' do
      expect {
        described_class.perform_now(import.id, [row.id])
      }.not_to change { [import.reload.status, row.reload.status] }
    end
  end

  context 'when a sibling row is orphaned in processing (worker killed)' do
    # A row whose worker died (OOM, SIGKILL, deploy without graceful drain) stays
    # in `processing` indefinitely. Once it's been there longer than the stall window,
    # it must not block the import from completing — otherwise a dead worker
    # permanently jams every import that lost a row.
    let!(:orphaned_row) do
      create(:import_row, import: import, row_number: 2, status: :processing,
             data: { 'slug' => 'orphan', 'sku' => 'ORPHAN', 'name' => 'Orphan', 'price' => '1.00' }.to_json)
    end

    before do
      orphaned_row.update_columns(updated_at: (Spree::ImportRow::STALLED_PROCESSING_AFTER + 5.minutes).ago)
      import.update_columns(processing_groups_count: 2, completed_groups_count: 1)
    end

    it 'completes the import despite the stalled row' do
      described_class.perform_now(import.id, [row.id])

      expect(import.reload.status).to eq('completed')
      expect(orphaned_row.reload.status).to eq('processing') # left alone for operator review
    end
  end

  context 'when a sibling row is still actively processing' do
    let!(:active_row) do
      create(:import_row, import: import, row_number: 2, status: :processing,
             data: { 'slug' => 'active', 'sku' => 'ACTIVE', 'name' => 'Active', 'price' => '1.00' }.to_json)
    end

    before do
      import.update_columns(processing_groups_count: 2, completed_groups_count: 1)
    end

    it 'does not complete the import while a live worker is still on a row' do
      described_class.perform_now(import.id, [row.id])

      expect(import.reload.status).to eq('processing')
    end
  end

  context 'with product + variant rows in a group' do
    let!(:variant_row) do
      create(:import_row, import: import, row_number: 2, status: :pending,
             data: { 'slug' => 'test-product', 'sku' => 'SKU2', 'price' => '19.99', 'option1_name' => 'Color', 'option1_value' => 'Red' }.to_json)
    end

    before do
      allow_any_instance_of(Spree::Import).to receive(:csv_headers).and_return(['slug', 'sku', 'name', 'price', 'option1_name', 'option1_value'])
      import.mappings.destroy_all
      seed_import_mappings(import)
    end

    it 'creates product and variant in row_number order' do
      expect {
        described_class.perform_now(import.id, [variant_row.id, row.id])
      }.to change(Spree::Product, :count).by(1)

      expect(row.reload.status).to eq('completed')
      expect(variant_row.reload.status).to eq('completed')

      product = row.item
      expect(product.name).to eq('Test Product')
      expect(variant_row.item).to be_a(Spree::Variant)
      expect(variant_row.item.product).to eq(product)
      expect(variant_row.item.sku).to eq('SKU2')
    end
  end

  describe 'large import (bulk_process!)' do
    before do
      allow_any_instance_of(Spree::Import).to receive(:large_import?).and_return(true)
    end

    it 'creates the product via bulk_process!' do
      expect {
        described_class.perform_now(import.id, [row.id])
      }.to change(Spree::Product, :count).by(1)

      row.reload
      expect(row.status).to eq('completed')
      expect(row.item).to be_a(Spree::Product)
      expect(row.item.name).to eq('Test Product')
      expect(row.item.sku).to eq('SKU1')
    end

    context 'with product + variant rows' do
      let!(:variant_row) do
        create(:import_row, import: import, row_number: 2, status: :pending,
               data: { 'slug' => 'test-product', 'sku' => 'SKU2', 'price' => '19.99', 'option1_name' => 'Color', 'option1_value' => 'Red' }.to_json)
      end

      before do
        allow_any_instance_of(Spree::Import).to receive(:csv_headers).and_return(['slug', 'sku', 'name', 'price', 'option1_name', 'option1_value'])
        import.mappings.destroy_all
        seed_import_mappings(import)
      end

      it 'creates product and variant via bulk_process!' do
        expect {
          described_class.perform_now(import.id, [row.id, variant_row.id])
        }.to change(Spree::Product, :count).by(1)
         .and change(Spree::Variant, :count).by(1)

        row.reload
        variant_row.reload
        expect(row.status).to eq('completed')
        expect(variant_row.status).to eq('completed')

        product = row.item
        expect(product.name).to eq('Test Product')
        expect(variant_row.item.product).to eq(product)
        expect(variant_row.item.sku).to eq('SKU2')
      end
    end

    it 'disables events during processing' do
      events_were_disabled = false

      original_bulk_process = Spree::ImportRow.instance_method(:bulk_process!)
      allow_any_instance_of(Spree::ImportRow).to receive(:bulk_process!) do |row_instance, **kwargs|
        events_were_disabled = !Spree::Events.enabled?
        original_bulk_process.bind_call(row_instance, **kwargs)
      end

      described_class.perform_now(import.id, [row.id])

      expect(events_were_disabled).to be true
      expect(row.reload.status).to eq('completed')
    end

    it 'publishes import.progress every 10 groups' do
      # Need at least one row outside this group still pending, otherwise the import
      # finishes and the progress branch never fires.
      create(:import_row, import: import, row_number: 2, status: :pending,
             data: { 'slug' => 'other-product', 'sku' => 'SKU9', 'name' => 'Other', 'price' => '1.00' }.to_json)
      import.update_columns(processing_groups_count: 20, completed_groups_count: 9)

      expect_any_instance_of(Spree::Import).to receive(:publish_event).with('import.progress')

      described_class.perform_now(import.id, [row.id])
    end

    it 'does not publish progress on non-10th group' do
      create(:import_row, import: import, row_number: 2, status: :pending,
             data: { 'slug' => 'other-product', 'sku' => 'SKU9', 'name' => 'Other', 'price' => '1.00' }.to_json)
      import.update_columns(processing_groups_count: 20, completed_groups_count: 7)

      expect_any_instance_of(Spree::Import).not_to receive(:publish_event).with('import.progress')

      described_class.perform_now(import.id, [row.id])
    end
  end

  context "when the store's default locale differs from I18n.default_locale" do
    before { store.update_columns(default_locale: 'de') }

    it 'authors the base columns in the store locale instead of leaving them null' do
      # Mimics the enqueue-time locale a non-en store's request captures into the job.
      I18n.with_locale(:de) do
        expect {
          described_class.perform_now(import.id, [row.id])
        }.to change(Spree::Product, :count).by(1)
      end

      row.reload
      expect(row.status).to eq('completed')
      # The raw NOT NULL base column (not the translation) must be populated.
      expect(row.item.read_attribute(:name)).to eq('Test Product')
    end
  end

  describe 'a type that writes each group as one unit' do
    # A purchase-order import that writes each reference as one unit.
    let(:grouped_type) do
      Class.new(Spree::Imports::PurchaseOrders) do
        class_attribute :written, default: []

        def process_group!(rows, **)
          raise ArgumentError, 'bad group' if rows.any? { |row| row.data_json['sku'] == 'BAD' }

          self.class.written += [rows.map(&:row_number)]
          Spree::Supplier.create!(store: store, name: rows.first.data_json['reference'].presence || "Row #{rows.first.row_number}")
        end
      end
    end

    # The type is stubbed here rather than in a `before`: the outer group's
    # hooks create the import before this group's hooks run.
    let!(:import) do
      stub_const('Spree::Imports::GroupedTest', grouped_type)
      stub_const('Spree::ImportSchemas::GroupedTest', Spree::ImportSchemas::PurchaseOrders)
      allow(Spree).to receive(:import_types).and_return(Spree.import_types + [Spree::Imports::GroupedTest])
      create(:import, store: store, type: 'Spree::Imports::GroupedTest', status: :processing,
                      processing_groups_count: 1, completed_groups_count: 0)
    end
    let!(:row) { nil }

    before do
      allow_any_instance_of(Spree::Import).to receive(:csv_headers).and_return(%w[reference sku])
      seed_import_mappings(import)
    end

    def add_row(number, sku, reference: 'PO-1')
      create(:import_row, import: import, row_number: number, status: :pending,
                          data: { 'reference' => reference, 'sku' => sku }.to_json)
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

    it 'writes each row without a group value as a unit of its own' do
      rows = [add_row(1, 'A', reference: ''), add_row(2, 'B', reference: '')]

      described_class.perform_now(import.id, rows.map(&:id))

      expect(grouped_type.written).to eq([[1], [2]])
      expect(rows.map { |row| row.reload.status }).to all(eq('completed'))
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

    it 'rolls the record back when the rows cannot record it, so a retry writes it once' do
      calls = 0
      allow(Spree::ImportRow).to receive(:write_group_outcome).and_wrap_original do |method, scope, outcome|
        calls += 1
        raise ActiveRecord::StatementInvalid, 'lost connection' if calls == 1

        method.call(scope, outcome)
      end
      rows = [add_row(1, 'A')]

      expect { described_class.perform_now(import.id, rows.map(&:id)) }.not_to change(Spree::Supplier, :count)
      expect(rows.first.reload).to have_attributes(status: 'failed', validation_errors: 'lost connection')
    end

    it 'fails the rows of a group that wrote nothing' do
      grouped_type.class_eval do
        def process_group!(*, **) = raise(ActiveRecord::Rollback)
      end
      rows = [add_row(1, 'A')]

      described_class.perform_now(import.id, rows.map(&:id))

      expect(rows.first.reload).to have_attributes(status: 'failed', validation_errors: 'Nothing was written for these rows.')
    end

    it 'fails the rows of a group rolled back as it commits' do
      allow(Spree::ImportRow).to receive(:write_group_outcome).and_wrap_original do |method, scope, outcome|
        method.call(scope, outcome)
        raise ActiveRecord::Rollback if outcome[:status] == 'completed'

        outcome
      end
      rows = [add_row(1, 'A')]

      expect { described_class.perform_now(import.id, rows.map(&:id)) }.not_to change(Spree::Supplier, :count)
      expect(rows.first.reload.status).to eq('failed')
    end

    it 'keeps groups apart that differ only in case when the type says so' do
      grouped_type.class_eval do
        def group_key(value) = value.to_s.strip.presence
      end
      rows = [add_row(1, 'A', reference: 'ab-1'), add_row(2, 'B', reference: 'AB-1')]

      described_class.perform_now(import.id, rows.map(&:id))

      expect(grouped_type.written).to eq([[1], [2]])
    end

    describe 'row outcome events', events: true do
      let(:published) { [] }

      before do
        Spree::Events.reset!
        %w[import_row.completed import_row.failed].each do |name|
          Spree::Events.subscribe(name, async: false) { |event| published << event.name }
        end
        Spree::Events.activate!
      end

      after { Spree::Events.reset! }

      it 'publishes each completed row once a caller transaction commits' do
        rows = [add_row(1, 'A'), add_row(2, 'B')]

        ApplicationRecord.transaction do
          described_class.perform_now(import.id, rows.map(&:id))
          expect(published).to be_empty
        end

        expect(published).to eq(%w[import_row.completed import_row.completed])
      end

      it 'publishes each failed row once a caller transaction commits' do
        rows = [add_row(1, 'A'), add_row(2, 'BAD')]

        ApplicationRecord.transaction do
          described_class.perform_now(import.id, rows.map(&:id))
          expect(published).to be_empty
        end

        expect(published).to eq(%w[import_row.failed import_row.failed])
      end

      it 'publishes nothing for a silent import whose caller commits later' do
        import.update!(preferred_skip_events: true)
        rows = [add_row(1, 'A')]

        ApplicationRecord.transaction do
          described_class.perform_now(import.id, rows.map(&:id))
        end

        expect(published).to be_empty
      end

      it 'publishes nothing when the caller transaction rolls back' do
        rows = [add_row(1, 'A')]

        ApplicationRecord.transaction do
          described_class.perform_now(import.id, rows.map(&:id))
          raise ActiveRecord::Rollback
        end

        expect(published).to be_empty
      end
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

  describe 'atomic completion tracking' do
    it 'uses atomic SQL increment for completed_groups_count' do
      # Leave another row pending so the import doesn't finalize on this run; we want
      # to assert on the in-flight counter, not the final state.
      create(:import_row, import: import, row_number: 2, status: :pending,
             data: { 'slug' => 'other-product', 'sku' => 'SKUX', 'name' => 'Other', 'price' => '1.00' }.to_json)
      import.update_columns(processing_groups_count: 2, completed_groups_count: 0)

      described_class.perform_now(import.id, [row.id])

      expect(import.reload.completed_groups_count).to eq(1)
      expect(import.status).to eq('processing')
    end
  end
end
