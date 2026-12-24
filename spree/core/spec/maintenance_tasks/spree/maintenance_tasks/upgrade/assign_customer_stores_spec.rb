require 'spec_helper'

RSpec.describe Spree::MaintenanceTasks::Upgrade::AssignCustomerStores do
  use_record_fixtures

  let(:store) { @default_store }
  let(:other_store) { spree_stores(:other) }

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
    customer = spree_customers(:jane)
    spree_orders(:empty).tap { |order| order.update!(customer: customer, created_at: 2.days.ago) }
    Spree::Order.create!(
      email: 'buyer@example.com',
      store: other_store,
      customer: Spree.customer_class.create!(email: 'customer1@example.com', password: 'secret123', first_name: 'Jane', last_name: 'Doe',
                                             store: other_store)
    ).update_column(:customer_id, customer.id)
    storeless(customer)

    run = run_task

    expect(customer.reload.store_id).to eq(other_store.id)
    expect(run.tallies).to include('assigned' => 1)
  end

  it 'gives a customer with no orders the default store' do
    customer = storeless(spree_customers(:jane))

    run_task

    expect(customer.reload.store_id).to eq(store.id)
  end

  it "stamps the store on the customer's identities and tags" do
    customer = Spree.customer_class.create!(
      email: 'customer2@example.com',
      password: 'secret123',
      first_name: 'Jane',
      last_name: 'Doe',
      tag_list: ['vip']
    )
    identity = Spree::UserIdentity.create!(provider: 'email', uid: 'user_1', user: customer)
    storeless(customer)
    identity.update_column(:store_id, nil)
    ActsAsTaggableOn::Tagging.where(taggable: customer).update_all(tenant: nil)

    run_task

    expect(identity.reload.store_id).to eq(store.id)
    expect(ActsAsTaggableOn::Tagging.where(taggable: customer).pluck(:tenant)).to eq([store.id.to_s])
  end

  it 'leaves a customer without a store when the store already holds their email' do
    customer = storeless(Spree.customer_class.create!(
                           password: 'secret123',
                           first_name: 'Jane',
                           last_name: 'Doe',
                           email: 'ada@example.com'
                         ))
    # Written around validations: Spree::Customer refuses a store-less customer's email.
    spree_customers(:jane).update_column(:email, 'ada@example.com')

    run = run_task

    expect(customer.reload.store_id).to be_nil
    expect(run.tallies).to include('skipped_email_taken' => 1)
  end

  it 'leaves a customer without a store when the store holds their email in another casing' do
    customer = storeless(Spree.customer_class.create!(
                           password: 'secret123',
                           first_name: 'Jane',
                           last_name: 'Doe',
                           email: 'Ada@example.com'
                         ))
    spree_customers(:jane).update_column(:email, 'ada@example.com')

    run = run_task

    expect(customer.reload.store_id).to be_nil
    expect(run.tallies).to include('skipped_email_taken' => 1)
  end

  it 'leaves customers without a store when they hold the same email in different casings' do
    upper = storeless(Spree.customer_class.create!(
                        password: 'secret123',
                        first_name: 'Jane',
                        last_name: 'Doe',
                        email: 'Ada@example.com'
                      ))
    lower = storeless(spree_customers(:jane))
    lower.update_column(:email, 'ada@example.com')

    run = run_task

    expect([upper.reload.store_id, lower.reload.store_id]).to eq([nil, nil])
    expect(run.tallies).to include('skipped_email_taken' => 2)
  end

  it 'leaves a customer without a store when the store already holds their social account' do
    customer = spree_customers(:jane)
    identity = Spree::UserIdentity.create!(provider: 'email', uid: 'user_2', user: customer)
    storeless(customer)
    identity.update_column(:store_id, nil)
    Spree::UserIdentity.create!(user: spree_customers(:sam), provider: identity.provider, uid: identity.uid)

    run = run_task

    expect(customer.reload.store_id).to be_nil
    expect(identity.reload.store_id).to be_nil
    expect(run.tallies).to include('skipped_identity_taken' => 1)
  end

  it 'leaves customers that have a store alone' do
    customer = Spree.customer_class.create!(
      email: 'customer6@example.com',
      password: 'secret123',
      first_name: 'Jane',
      last_name: 'Doe',
      store: other_store
    )

    expect { run_task }.not_to(change { customer.reload.store_id })
  end

  it 'reports without writing in a dry run' do
    customer = storeless(spree_customers(:jane))

    run = run_task(dry_run: true)

    expect(customer.reload.store_id).to be_nil
    expect(run.tallies).to include('would_assign' => 1)
  end
end
