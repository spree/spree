require 'spec_helper'

RSpec.describe Spree::MaintenanceTasks::Upgrade::AssignCustomerStores do
  let(:store) { @default_store }
  let(:other_store) { create(:store) }

  def storeless(customer)
    customer.update_column(:store_id, nil)
    customer
  end

  def run_task(dry_run: false)
    result = Spree::MaintenanceTasks::Start.call(task_name: described_class.name, dry_run: dry_run, initiated_via: 'cli')
    Spree::MaintenanceTasks::RunJob.perform_now(result.value.id)
    result.value.reload
  end

  it 'gives a customer the store of their latest order' do
    customer = create(:customer)
    create(:order, store: store, customer: customer, created_at: 2.days.ago)
    create(:order, store: other_store, customer: create(:customer, store: other_store)).update_column(:customer_id, customer.id)
    storeless(customer)

    run = run_task

    expect(customer.reload.store_id).to eq(other_store.id)
    expect(run.tallies).to include('assigned' => 1)
  end

  it 'gives a customer with no orders the default store' do
    customer = storeless(create(:customer))

    run_task

    expect(customer.reload.store_id).to eq(store.id)
  end

  it "stamps the store on the customer's identities and tags" do
    customer = create(:customer, tag_list: ['vip'])
    identity = create(:user_identity, user: customer)
    storeless(customer)
    identity.update_column(:store_id, nil)
    ActsAsTaggableOn::Tagging.where(taggable: customer).update_all(tenant: nil)

    run_task

    expect(identity.reload.store_id).to eq(store.id)
    expect(ActsAsTaggableOn::Tagging.where(taggable: customer).pluck(:tenant)).to eq([store.id.to_s])
  end

  it 'leaves a customer without a store when the store already holds their email' do
    customer = storeless(create(:customer, email: 'ada@example.com'))
    # Written around validations: Spree::Customer refuses a store-less customer's email.
    create(:customer).update_column(:email, 'ada@example.com')

    run = run_task

    expect(customer.reload.store_id).to be_nil
    expect(run.tallies).to include('skipped_email_taken' => 1)
  end

  it 'leaves a customer without a store when the store holds their email in another casing' do
    customer = storeless(create(:customer, email: 'Ada@example.com'))
    create(:customer).update_column(:email, 'ada@example.com')

    run = run_task

    expect(customer.reload.store_id).to be_nil
    expect(run.tallies).to include('skipped_email_taken' => 1)
  end

  it 'leaves customers without a store when they hold the same email in different casings' do
    upper = storeless(create(:customer, email: 'Ada@example.com'))
    lower = storeless(create(:customer))
    lower.update_column(:email, 'ada@example.com')

    run = run_task

    expect([upper.reload.store_id, lower.reload.store_id]).to eq([nil, nil])
    expect(run.tallies).to include('skipped_email_taken' => 2)
  end

  it 'leaves a customer without a store when the store already holds their social account' do
    customer = create(:customer)
    identity = create(:user_identity, user: customer)
    storeless(customer)
    identity.update_column(:store_id, nil)
    create(:user_identity, user: create(:customer), provider: identity.provider, uid: identity.uid)

    run = run_task

    expect(customer.reload.store_id).to be_nil
    expect(identity.reload.store_id).to be_nil
    expect(run.tallies).to include('skipped_identity_taken' => 1)
  end

  it 'leaves customers that have a store alone' do
    customer = create(:customer, store: other_store)

    expect { run_task }.not_to(change { customer.reload.store_id })
  end

  it 'reports without writing in a dry run' do
    customer = storeless(create(:customer))

    run = run_task(dry_run: true)

    expect(customer.reload.store_id).to be_nil
    expect(run.tallies).to include('would_assign' => 1)
  end
end
