require 'spec_helper'

RSpec.describe SpreeAdyen::MaintenanceTasks::RecordPspReferences do
  use_record_fixtures

  let(:gateway) do
    SpreeAdyen::Gateway.create!(
      name: 'Adyen 1',
      preferences: { api_key: ENV.fetch('ADYEN_API_KEY', 'adyen_api_key_test'),
                     merchant_account: ENV.fetch('ADYEN_MERCHANT_ACCOUNT', 'SpreeTestECOM'),
                     test_mode: true },
      store: @default_store
    )
  end
  let(:order) { spree_orders(:draft) }
  let!(:payment) { payment_with_metadata('PSPOLD0000000001') }

  def payment_with_metadata(psp_reference)
    adyen_session_payment(gateway: gateway, order: order, amount: 1, psp_reference: nil).tap do |payment|
      payment.update_columns(metadata: { 'adyen_psp_reference' => psp_reference, 'adyen_variant' => 'visa' }.compact)
    end
  end

  def run_task(dry_run: false)
    result = Spree::MaintenanceTasks::Start.call(task_name: described_class.name, initiated_via: 'cli', dry_run: dry_run)
    Spree::MaintenanceTasks::RunJob.perform_now(result.value.id)
    result.value.reload
  end

  it 'copies the reference and leaves the metadata, once' do
    without_reference = payment_with_metadata(nil)

    expect(run_task.tallies).to eq('recorded' => 1, 'without_reference' => 1)
    expect(payment.reload.external_id_for('adyen')).to eq('PSPOLD0000000001')
    expect(payment.metadata).to eq('adyen_psp_reference' => 'PSPOLD0000000001', 'adyen_variant' => 'visa')
    expect(without_reference.reload.external_references).to be_empty
    expect(run_task.tallies).to eq('without_reference' => 1)
  end

  it 'carries on past a reference another payment already has' do
    duplicate = payment_with_metadata('PSPOLD0000000001')
    last = payment_with_metadata('PSPOLD0000000002')

    run = run_task

    expect(run.status).to eq('succeeded')
    expect(run.tallies).to eq('recorded' => 2, 'refused' => 1)
    expect(duplicate.reload.external_references).to be_empty
    expect(last.reload.external_id_for('adyen')).to eq('PSPOLD0000000002')
  end

  it 'carries on past a payment whose order is gone' do
    orphan = payment_with_metadata('PSPOLD0000000002')
    orphan.update_columns(order_id: nil)

    expect(run_task.tallies).to eq('recorded' => 1, 'without_owner' => 1)
  end

  it 'reports without writing in a dry run' do
    expect(run_task(dry_run: true).tallies).to eq('would_record' => 1)
    expect(payment.reload.external_references).to be_empty
  end
end
