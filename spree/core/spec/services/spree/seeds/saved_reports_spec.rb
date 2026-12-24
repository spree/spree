require 'spec_helper'

RSpec.describe Spree::Seeds::SavedReports do
  use_record_fixtures

  let(:store) { @default_store }

  it 'seeds the classic report set once per store' do
    expect { described_class.call }.to change { store.saved_reports.seeded.count }
      .from(0).to(described_class::REPORTS.size)

    expect { described_class.call }.not_to change { store.saved_reports.count }
    expect(store.saved_reports.find_by(name: 'Top products').reporting_query.dimensions.first[:dimension].name).to eq(:product)
  end

  it 'seeds failed payments by reason and by type' do
    described_class.call

    by_dimension = ['Failed payments by reason', 'Failed payments by category'].index_with do |name|
      store.saved_reports.find_by(name: name).reporting_query.dimensions.first[:dimension].name
    end
    expect(by_dimension).to eq('Failed payments by reason' => :failure_kind, 'Failed payments by category' => :failure_category)
  end

  # Validation proves a seeded query names real members; only running it proves
  # the compiler can express that combination against a database.
  it 'seeds only queries that actually execute' do
    spree_orders(:placed).tap { |order| order.update!(completed_at: 3.days.ago) }

    described_class::REPORTS.each do |report|
      query = Spree::Reporting::Query.new(store: store, params: report[:query].deep_symbolize_keys)
      expect { query.execute }.not_to raise_error, "#{report[:key]} failed"
    end
  end

  it 'does not re-create the built-ins when the locale changes' do
    described_class.call
    seeded = store.saved_reports.seeded.count

    # The names are translated, so a store seeded in one language must still
    # recognise its own built-ins when the seeder next runs in another.
    I18n.with_locale(:de) do
      expect { described_class.call }.not_to change { store.saved_reports.count }
    end
    expect(store.saved_reports.seeded.count).to eq(seeded)
  end

  it 'treats a merchant report differing only in case as already present' do
    Spree::SavedReport.create!(store: store, name: 'top products', query: { 'metrics' => %w[orders], 'dimensions' => %w[channel] })

    expect { described_class.call }.not_to raise_error
    expect(store.saved_reports.where('LOWER(name) = ?', 'top products').count).to eq(1)
  end
end
