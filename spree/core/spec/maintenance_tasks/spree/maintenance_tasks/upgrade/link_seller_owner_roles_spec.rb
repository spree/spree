require 'spec_helper'

RSpec.describe Spree::MaintenanceTasks::Upgrade::LinkSellerOwnerRoles do
  let(:store) { @default_store }
  let(:seller_keys_from_6_1) { Spree.permissions.grantable_keys(:seller) - described_class::ADDED_IN_6_2 }

  def run_task(dry_run: false)
    result = Spree::MaintenanceTasks::Start.call(task_name: described_class.name, dry_run: dry_run, initiated_via: 'cli')
    Spree::MaintenanceTasks::RunJob.perform_now(result.value.id)
    result.value.reload
  end

  def create_seller(name = 'Northwind')
    Spree::Seller.create!(store: store, name: name)
  end

  # An owner role as 6.1 created it: unlinked, holding every seller key of the day.
  def owner_role_from_6_1(seller, permissions = seller_keys_from_6_1)
    Spree::Role.create!(resource: seller, name: Spree::Role::ADMIN_ROLE, mutable: false, permissions: permissions)
  end

  it 'links owners of a store that already has sellers, keeping their stored permissions' do
    role = owner_role_from_6_1(create_seller)

    run = run_task

    owner = store.seller_roles.find_by!(owner: true)
    expect(role.reload).to have_attributes(seller_role: owner, name: 'Owner')
    expect(role[:permissions]).to match_array(seller_keys_from_6_1)
    expect(run.tallies['owner_role_linked']).to eq(1)
  end

  it 'leaves an owner role narrowed by hand unlinked, and counts it' do
    role = owner_role_from_6_1(create_seller, seller_keys_from_6_1 - %w[write_products])

    run = run_task

    expect(role.reload.seller_role).to be_nil
    expect(role.permissions).not_to include('write_products')
    expect(run.tallies['narrowed_owner_left_unlinked']).to eq(1)
  end

  # Even when no owner holds it: the task cannot tell a key opened later
  # from one taken from every owner, so it never gives one back.
  it 'leaves owners unlinked when every one of them lacks a key' do
    roles = %w[Northwind Lakeside].map { |name| owner_role_from_6_1(create_seller(name), seller_keys_from_6_1 - %w[write_products]) }

    run = run_task

    expect(roles.map { |role| role.reload.seller_role }).to all(be_nil)
    expect(run.tallies['narrowed_owner_left_unlinked']).to eq(2)
  end

  it 'adds rows a seller is missing for other definitions, and can run again' do
    seller = create_seller
    owner_role_from_6_1(seller)
    definition = Spree::SellerRole.create!(store: store, name: 'Packer', permissions: %w[read_orders])
    seller.roles.where(seller_role: definition).delete_all

    first = run_task
    Spree::MaintenanceTaskRun.last.update!(status: 'succeeded')
    second = run_task

    expect(seller.roles.where(seller_role: definition).count).to eq(1)
    expect(first.tallies['linked_role_added']).to eq(1)
    expect(second.tallies).to be_empty
  end

  it 'changes nothing in a dry run' do
    role = owner_role_from_6_1(create_seller)

    run = run_task(dry_run: true)

    expect(role.reload.seller_role).to be_nil
    expect(run.tallies['would_link_owner_role']).to eq(1)
  end
end
