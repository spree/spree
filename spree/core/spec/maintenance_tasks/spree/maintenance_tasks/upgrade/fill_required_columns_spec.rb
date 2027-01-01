require 'spec_helper'

RSpec.describe Spree::MaintenanceTasks::Upgrade::FillRequiredColumns do
  use_record_fixtures

  let(:store) { @default_store }
  let(:order) { spree_orders(:placed) }
  let(:product) { spree_products(:shirt) }

  def run_task(dry_run: false)
    result = Spree::MaintenanceTasks::Start.call(task_name: described_class.name, initiated_via: 'cli', dry_run: dry_run)
    Spree::MaintenanceTasks::RunJob.perform_now(result.value.id)
    result.value.reload
  end

  before { Spree::Store.where.not(id: store.id).update_all(deleted_at: Time.current) }

  it 'names only columns that can still be empty' do
    listed = [described_class::BOOLEANS, described_class::LISTED].flat_map do |columns_by_model|
      columns_by_model.flat_map { |model_name, columns| columns.map { |column| [model_name, column] } }
    end
    listed += (described_class::STORE_OWNED + described_class::LEFT_BY_A_DELETED_STORE).map { |model_name| [model_name, 'store_id'] }

    expect(listed.uniq).to eq(listed)
    expect(listed.reject { |model_name, column| model_name.constantize.columns_hash[column]&.null }).to be_empty
  end

  it 'fills booleans as they read today, leaving updated_at alone' do
    method = spree_payment_methods(:credit_card)
    method.update_columns(active: nil)
    order.update_columns(store_owner_notification_delivered: nil, updated_at: 2.days.ago.round)

    run = nil
    expect { run = run_task }.not_to(change { order.reload.updated_at })

    expect(run).to be_succeeded
    expect(method.reload.active).to be(false)
    expect(order.reload).to have_attributes(store_owner_notification_delivered: false)
    expect(run.tallies).to include('filled_spree_payment_methods_active' => 1, 'filled_spree_orders_store_owner_notification_delivered' => 1)
  end

  it 'gives a record without a store the only store' do
    order.update_columns(store_id: nil)

    run_task

    expect(order.reload.store_id).to eq(store.id)
  end

  it 'lists a product a deleted store left behind, and fills one already deleted' do
    deleted = spree_products(:mug)
    product.update_columns(store_id: nil)
    deleted.update_columns(store_id: nil, deleted_at: Time.current)

    expect { run_task }.to output(/spree_products\.store_id is empty in 1 row: id #{product.id}$/).to_stdout

    expect(Spree::Product.unscoped.find(product.id).store_id).to be_nil
    expect(Spree::Product.unscoped.find(deleted.id).store_id).to eq(store.id)
  end

  it 'lists a record whose name the store already uses, and fills the others' do
    taken, free, clashing = Array.new(3) { |index| Spree::DataFeed.create!(name: "Feed #{index}", store: store) }
    free.update_columns(store_id: nil)
    clashing.update_columns(store_id: nil, name: taken.name)

    expect { run_task }.to output(/spree_data_feeds\.store_id is empty in 1 row: id #{clashing.id}$/).to_stdout
    expect(free.reload.store_id).to eq(store.id)
  end

  it 'lists a category and a tax category, which could upset the tree and the default of the store' do
    category = Spree::Category.create!(name: 'Garden', store: store)
    tax_category = Spree::TaxCategory.create!(name: 'Food', store: store)
    [category, tax_category].each { |record| record.update_columns(store_id: nil) }

    lines = /spree_categories\.store_id .*: id #{category.id}$.*spree_tax_categories\.store_id .*: id #{tax_category.id}$/m
    expect { run_task }.to output(lines).to_stdout
    expect([category, tax_category].map { |record| record.reload.store_id }).to eq([nil, nil])
  end

  it 'lists a tax rate, which the store would start to charge' do
    tax_category = Spree::TaxCategory.create!(name: 'Food', store: store)
    tax_rate = Spree::TaxRate.create!(name: 'VAT', amount: 0.2, tax_category: tax_category, store: store)
    tax_rate.update_columns(store_id: nil)

    expect { run_task }.to output(/spree_tax_rates\.store_id is empty in 1 row: id #{tax_rate.id}$/).to_stdout
    expect(tax_rate.reload.store_id).to be_nil
  end

  it 'keeps the default wishlist a customer already has in the store the only one' do
    customer, other_customer = Array.new(2) { |index| store.customers.create!(email: "wishlist-#{index}@example.com") }
    joining = customer.wishlists.create!(name: 'Old', store: store, is_default: true)
    only = other_customer.wishlists.create!(name: 'Only', store: store, is_default: true)
    Spree::Wishlist.where(id: [joining.id, only.id]).update_all(store_id: nil)
    own = customer.wishlists.create!(name: 'Current', store: store, is_default: true)

    run_task

    expect(joining.reload.store_id).to eq(store.id)
    expect(customer.wishlists.where(is_default: true)).to contain_exactly(own)
    expect(only.reload).to have_attributes(store_id: store.id, is_default: true)
  end

  it 'assigns no store when there are two' do
    create_store(name: 'Second', code: 'second', url: 'second.example.com')
    order.update_columns(store_id: nil)

    expect { run_task }.to output(/spree_orders\.store_id is empty in 1 row: id #{order.id}$/).to_stdout
    expect(order.reload.store_id).to be_nil
  end

  it 'lists what only the merchant can say and changes nothing in it' do
    payment = create_payment(order: order)
    payment.update_columns(status: nil)
    order.update_columns(payment_total: nil)

    run = nil
    expect { run = run_task }.to output(/spree_payments\.status is empty in 1 row: id #{payment.id}$/).to_stdout

    expect(run.tallies).to include('empty_spree_payments_status' => 1, 'empty_spree_orders_payment_total' => 1)
    expect([payment.reload.status, order.reload.payment_total]).to eq([nil, nil])
  end

  it 'changes nothing in a dry run' do
    order.update_columns(store_id: nil, accept_marketing: nil)

    run = nil
    expect { run = run_task(dry_run: true) }.not_to output(/spree_orders/).to_stdout

    expect(run.tallies).to include('would_fill_spree_orders_store_id' => 1, 'would_fill_spree_orders_accept_marketing' => 1)
    expect(order.reload).to have_attributes(store_id: nil, accept_marketing: nil)
  end
end
