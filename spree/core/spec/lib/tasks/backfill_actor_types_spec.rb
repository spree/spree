require 'spec_helper'
require 'rake'

describe 'spree:upgrade:backfill_actor_types' do
  use_record_fixtures

  subject { Rake::Task[task_name] }

  let(:task_name) { 'spree:upgrade:backfill_actor_types' }

  before(:all) do
    Rake::Task.define_task(:environment)
    load Spree::Core::Engine.root.join('lib', 'tasks', 'backfill_actor_types.rake')
  end

  before { subject.reenable }

  let(:store) { @default_store }
  let(:admin_user) { spree_admin_users(:admin) }
  let(:admin_user_type) { Spree.admin_user_class.to_s }

  def canceled_order(canceler)
    spree_orders(:empty).tap { |order| order.update!(canceler: canceler) }
  end

  # What a row written before the type column existed looks like.
  def strip_type!(record, name)
    record.class.where(id: record.id).update_all(:"#{name}_type" => nil)
    record.reload
  end

  it 'names the admin user class on an order that had only an id' do
    order = canceled_order(admin_user)
    strip_type!(order, :canceler)

    subject.invoke

    expect(order.reload.canceler_type).to eq(admin_user_type)
  end

  it 'names it on an order with an empty type too' do
    order = canceled_order(admin_user)
    order.update_columns(canceler_type: '')

    subject.invoke

    expect(order.reload.canceler_type).to eq(admin_user_type)
  end

  it 'names it on a soft-deleted record too' do
    credit = create_store_credit(customer: spree_customers(:ana), amount: 150, created_by: admin_user)
    credit.update_columns(created_by_type: nil, deleted_at: Time.current)

    subject.invoke

    expect(Spree::StoreCredit.with_deleted.find(credit.id).created_by_type).to eq(admin_user_type)
  end

  it 'covers every model that declares an actor' do
    purchase_order = Spree::PurchaseOrder.create!(
      store: store,
      supplier: Spree::Supplier.create!(name: 'Okafor Textiles', store: store),
      destination_location: spree_stock_locations(:warehouse)
    )
    item = purchase_order.items.create!(variant: spree_variants(:shirt), quantity_ordered: 10, unit_cost: 12.5)
    receipt = Spree::StockReceipt.new(receivable: purchase_order, store: store, received_at: Time.current, received_by: admin_user)
    receipt.items.build(line: item, quantity_accepted: 10)
    receipt.save!
    strip_type!(receipt, :received_by)

    subject.invoke

    expect(receipt.reload.received_by_type).to eq(admin_user_type)
  end

  it 'leaves an actor that is already named alone' do
    key = create_api_key(name: 'API key 1', scopes: ['write_all'], store: store)
    order = canceled_order(key)

    subject.invoke

    expect(order.reload.canceler_type).to eq('Spree::ApiKey')
    expect(order.canceler).to eq(key)
  end

  it 'leaves a row with no actor alone' do
    order = spree_orders(:empty)

    subject.invoke

    expect(order.reload.canceler_type).to be_nil
    expect(order.canceler_id).to be_nil
  end

  it 'is idempotent' do
    order = canceled_order(admin_user)
    strip_type!(order, :canceler)

    subject.invoke
    subject.reenable
    expect { subject.invoke }.not_to change { order.reload.canceler_type }
  end

  it 'stops the transitional reader from warning' do
    order = canceled_order(admin_user)
    strip_type!(order, :canceler)

    subject.invoke

    expect(Spree::Deprecation).not_to receive(:warn)
    expect(order.reload.canceler).to eq(admin_user)
  end
end
