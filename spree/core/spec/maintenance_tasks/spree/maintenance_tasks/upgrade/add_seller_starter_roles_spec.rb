require 'spec_helper'

RSpec.describe Spree::MaintenanceTasks::Upgrade::AddSellerStarterRoles do
  let(:store) { @default_store }

  def run_task
    result = Spree::MaintenanceTasks::Start.call(task_name: described_class.name, dry_run: false, initiated_via: 'cli')
    Spree::MaintenanceTasks::RunJob.perform_now(result.value.id)
    result.value.reload
  end

  it 'adds the starter roles, skipping a name already in use' do
    existing = Spree::SellerRole.create!(store: store, name: 'catalog', permissions: %w[read_products])

    run_task

    expect(store.seller_roles.pluck(:name)).to include('Manager', 'Orders', 'Finance')
    expect(existing.reload.permissions).to eq(%w[read_products])
    expect(store.seller_roles.where('LOWER(name) = ?', 'catalog').count).to eq(1)
  end

  it 'gives the starter roles the permissions the plan names' do
    run_task

    expect(store.seller_roles.find_by!(name: 'Finance').permissions).to eq(%w[read_dashboard read_orders read_seller_earnings])
  end
end
