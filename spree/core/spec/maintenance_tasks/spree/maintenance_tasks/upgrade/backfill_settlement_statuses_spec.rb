require 'spec_helper'

RSpec.describe Spree::MaintenanceTasks::Upgrade::BackfillSettlementStatuses do
  use_record_fixtures

  let(:store) { @default_store }
  let(:order) { spree_orders(:placed) }
  let(:payment) do
    Spree::Payment.create!(
      payment_method: spree_payment_methods(:credit_card),
      source: spree_credit_cards(:ready_to_ship),
      response_code: 'BGS-1',
      order: order,
      status: 'completed',
      amount: 100
    )
  end

  let!(:unset_capture) { payment.capture_events.create!(amount: 10).tap { |event| event.update_column(:status, nil) } }
  let!(:requested_capture) { payment.capture_events.create!(amount: 10, status: 'requested', transaction_id: 'capture-1') }
  let!(:unset_refund) do
    Spree::Refund.create!(
      transaction_id: 'refund-1',
      reason: Spree::RefundReason.create!(name: 'Goodwill 1'),
      status: 'completed',
      payment: payment,
      amount: 10
    ).tap { |refund| refund.update_column(:status, nil) }
  end
  let!(:failed_refund) do
    Spree::Refund.create!(
      transaction_id: 'refund-2',
      reason: Spree::RefundReason.create!(name: 'Goodwill 2'),
      status: 'failed',
      failure_reason: 'Refused by the provider',
      payment: payment,
      amount: 10
    )
  end

  def run_task(dry_run: false)
    result = Spree::MaintenanceTasks::Start.call(task_name: described_class.name, dry_run: dry_run, initiated_via: 'cli')
    Spree::MaintenanceTasks::RunJob.perform_now(result.value.id)
    result.value.reload
  end

  it 'marks empty capture events and refunds completed' do
    run = run_task

    expect(unset_capture.reload.read_attribute(:status)).to eq('completed')
    expect(unset_refund.reload.read_attribute(:status)).to eq('completed')
    expect(run.tallies).to include('capture_events_completed' => 1, 'refunds_completed' => 1)
  end

  it 'leaves requested and failed rows alone' do
    run_task

    expect(requested_capture.reload.status).to eq('requested')
    expect(failed_refund.reload.status).to eq('failed')
  end

  it 'changes nothing on a second run' do
    run_task

    expect { run_task }.not_to(change { [unset_capture.reload.updated_at, unset_refund.reload.updated_at] })
  end

  it 'reports without writing in a dry run' do
    run = run_task(dry_run: true)

    expect(unset_capture.reload.read_attribute(:status)).to be_nil
    expect(run.tallies).to include('capture_events_would_complete' => 1, 'refunds_would_complete' => 1)
  end
end
