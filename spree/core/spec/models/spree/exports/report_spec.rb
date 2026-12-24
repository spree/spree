require 'spec_helper'

RSpec.describe Spree::Exports::Report, type: :model do
  use_record_fixtures :catalog

  let(:store) { @default_store }
  let(:admin) { spree_admin_users(:admin) }
  let(:query) { { 'metrics' => %w[total_sales orders], 'dimensions' => %w[channel] } }

  before { Spree::Order.create!(store: store, email: 'buyer@example.com', currency: 'USD', status: 'placed', completed_at: 3.days.ago, item_total: 10, total: 10) }

  it 'requires a user so members are authorized like the API' do
    export = described_class.new(store: store, search_params: { query: query })
    expect(export).not_to be_valid
    expect(export.errors[:user]).to be_present
  end

  it 'writes a dimensionless report as a single totals row' do
    export = described_class.create!(store: store, user: admin,
                                     search_params: { query: { 'metrics' => %w[total_sales orders] } })
    export.generate_csv

    rows = CSV.read(export.send(:export_tmp_file_path))
    expect(rows.first).to eq(['Total sales', 'Orders'])
    expect(rows.length).to eq(2)
    expect(rows.last.last.to_i).to eq(1)
  end

  it 'refuses search_params that are not an object' do
    export = described_class.new(store: store, user: admin, search_params: '[]')
    expect(export).not_to be_valid
    expect(export.errors.details[:search_params]).to include(hash_including(error: :invalid_reporting_query))
  end

  it 'refuses at create a query that does not compile' do
    export = described_class.new(store: store, user: admin, search_params: { query: { 'metrics' => %w[nope] } })
    expect(export).not_to be_valid
    expect(export.errors[:search_params]).to be_present
  end

  it 'refuses at create a member the requesting user may not read' do
    viewer = Spree.admin_user_class.create!(email: 'viewer@example.com', password: 'secret123')
    Spree::RoleUser.create!(
      user: viewer,
      role: Spree::Role.create!(name: 'Role 1', resource: @default_store, permissions: %w[read_reports read_orders])
    )
    export = described_class.new(store: store, user: viewer,
                                 search_params: { query: { 'metrics' => %w[net_sales], 'dimensions' => %w[product] } })

    expect(export).not_to be_valid
    expect(export.errors.details[:base]).to include(hash_including(error: :forbidden_reporting_member))
  end

  it 'gates on the reports scope and anchors on saved reports' do
    expect(described_class.required_scope).to eq(:reports)
    expect(described_class.model_class).to eq(Spree::SavedReport)
  end

  it 'writes labeled headers, one row per group, and a totals line' do
    export = described_class.create!(store: store, user: admin, search_params: { query: query })
    export.generate_csv

    rows = CSV.read(export.send(:export_tmp_file_path))
    expect(rows.first).to eq(['Sales channel', 'Total sales', 'Orders'])
    expect(rows.length).to eq(3) # header + one channel + total
    # Hydrated like the API: the channel's name, never its database id.
    expect(rows[1].first).to eq(Spree::Order.complete.last.channel.name)
    expect(rows.last.first).to eq('Total')
    expect(rows.last.last.to_i).to eq(1)
  end

  describe '#required_key_scopes' do
    it 'names the key scopes of the members the query breaks down by' do
      export = described_class.new(store: store, user: admin,
                                   search_params: { query: { 'metrics' => %w[total_sales], 'dimensions' => %w[customer] } })

      expect(export.required_key_scopes).to include('read_customers')
    end

    it 'is nil when the stored query no longer compiles, so callers refuse it' do
      export = described_class.new(store: store, user: admin,
                                   search_params: { query: { 'metrics' => %w[total_sales], 'dimensions' => %w[removed_dimension] } })

      expect(export.required_key_scopes).to be_nil
    end

    it 'asks nothing extra of exports whose rows do not depend on a query' do
      expect(Spree::Exports::Products.new(store: store).required_key_scopes).to eq([])
    end
  end
end
