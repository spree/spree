require 'spec_helper'

RSpec.describe SpreeAdyen::MaintenanceTasks::MigratePayments do
  let(:store) { @default_store }
  let(:gateway) do
    SpreeAdyen::Gateway.create!(
      name: 'Adyen 1',
      preferences: { api_key: ENV.fetch('ADYEN_API_KEY', 'adyen_api_key_test'),
                     merchant_account: ENV.fetch('ADYEN_MERCHANT_ACCOUNT', 'SpreeTestECOM'),
                     test_mode: true },
      store: store
    )
  end
  let(:order) { Spree::Order.create!(store: store, currency: 'USD', email: 'buyer@example.com', total: 10) }

  def run_task(dry_run: false)
    result = Spree::MaintenanceTasks::Start.call(task_name: described_class.name, initiated_via: 'cli', dry_run: dry_run)
    Spree::MaintenanceTasks::RunJob.perform_now(result.value.id)
    result.value.reload
  end

  def legacy_payment(response_code: 'PSPLEGACY0000001', status: 'completed')
    create_payment(
      order: order,
      payment_method: gateway,
      amount: 10,
      response_code: response_code,
      source: nil,
      skip_source_requirement: true
    ).tap { |payment| payment.update_columns(status: status) }
  end

  # Inserted as an upgraded 5.x database holds it: payments no longer take new
  # custom fields.
  def legacy_custom_field_definition(key)
    Spree::CustomFieldDefinition.insert!(
      { store_id: store.id, namespace: 'adyen', key: key, filter_key: "adyen_#{key}", label: key.humanize,
        field_type: 'Spree::CustomFields::ShortText', resource_type: 'Spree::Payment' }
    )
    Spree::CustomFieldDefinition.find_by!(store: store, namespace: 'adyen', key: key)
  end

  it "copies a legacy checkout payment's response code into its external reference, leaving the code" do
    payment = legacy_payment

    run = run_task

    expect(payment.reload.external_id_for('adyen')).to eq('PSPLEGACY0000001')
    expect(payment.response_code).to eq('PSPLEGACY0000001')
    expect(run.tallies['converted']).to eq(1)
  end

  it 'copies the reference a session payment taken since 6.0 keeps in metadata' do
    Spree::PaymentSessions::Adyen.create!(
      order: order, payment_method: gateway, amount: order.total, currency: order.currency,
      external_id: 'CSSESSION6000001', status: 'completed'
    )
    payment = legacy_payment(response_code: 'CSSESSION6000001')
    payment.update_columns(metadata: { 'adyen_psp_reference' => 'PSPSESSION600001' })

    run = run_task

    expect(payment.reload.external_id_for('adyen')).to eq('PSPSESSION600001')
    expect(run.tallies['converted']).to eq(1)
  end

  it 'counts a payment-session payment without a PSP reference as unrecoverable' do
    Spree::PaymentSessions::Adyen.create!(
      order: order,
      payment_method: gateway,
      amount: order.total,
      currency: order.currency,
      external_id: 'CSSESSIONLEGACY1',
      status: 'completed'
    )
    payment = legacy_payment(response_code: 'CSSESSIONLEGACY1')
    allow(Rails.logger).to receive(:warn)

    run = run_task

    expect(payment.reload.external_references).to be_empty
    expect(run.tallies['unrecoverable']).to eq(1)
    expect(Rails.logger).to have_received(:warn).with(/payment #{payment.id} has no PSP reference/)
  end

  it 'carries on past a payment whose order is gone' do
    orphan = legacy_payment
    orphan.update_columns(order_id: nil)
    payment = legacy_payment(response_code: 'PSPLEGACY0000007')

    run = run_task

    expect(run.tallies).to include('without_owner' => 1, 'converted' => 1)
    expect(payment.reload.external_id_for('adyen')).to eq('PSPLEGACY0000007')
  end

  it "keeps a capture_pending payment's reference on its capture event when the order is gone" do
    orphan = legacy_payment(response_code: 'PSPLEGACY0000008', status: 'capture_pending')
    orphan.update_columns(order_id: nil)

    run_task

    expect(orphan.reload.capture_events.sole.transaction_id).to eq('PSPLEGACY0000008')
  end

  it 'never records a session id as the reference of a capture' do
    Spree::PaymentSessions::Adyen.create!(
      order: order, payment_method: gateway, amount: order.total, currency: order.currency,
      external_id: 'CSSESSIONLEGACY2', status: 'completed'
    )
    payment = legacy_payment(response_code: 'CSSESSIONLEGACY2', status: 'capture_pending')

    run_task

    expect(payment.reload.capture_events.sole.transaction_id).to be_nil
  end

  it 'moves the 5.x custom field references and removes the values and their definitions' do
    payment = legacy_payment
    capture_event = Spree::PaymentCaptureEvent.create!(payment: payment, amount: 10)
    payment.set_custom_field(legacy_custom_field_definition('capture_psp_reference'), 'PSPCAPTURE000001')
    payment.set_custom_field(legacy_custom_field_definition('cancellation_psp_reference'), 'PSPCANCEL0000001')
    payment.save!

    run_task

    expect(capture_event.reload.transaction_id).to eq('PSPCAPTURE000001')
    expect(payment.reload.metadata['adyen_cancel_references']).to eq(['PSPCANCEL0000001'])
    expect(payment.custom_fields).to be_empty
    expect(Spree::CustomFieldDefinition.where(namespace: 'adyen')).to be_empty
  end

  it 'marks capture_pending payments captured, with a capture event, and void_pending ones void' do
    capture_pending = legacy_payment(response_code: 'PSPLEGACY0000002', status: 'capture_pending')
    void_pending = legacy_payment(response_code: 'PSPLEGACY0000003', status: 'void_pending')

    run = run_task

    expect(capture_pending.reload.status).to eq('completed')
    expect(capture_pending.capture_events.sole).to have_attributes(amount: 10, status: 'completed')
    expect(void_pending.reload.status).to eq('void')
    expect(run.tallies['marked_done']).to eq(2)
  end

  it "records a capture_pending payment's capture reference on the capture event it creates" do
    payment = legacy_payment(response_code: 'PSPLEGACY0000004')
    payment.set_custom_field(legacy_custom_field_definition('capture_psp_reference'), 'PSPCAPTURE000002')
    payment.save!
    payment.update_columns(status: 'capture_pending')

    run_task

    expect(payment.reload.capture_events.sole.transaction_id).to eq('PSPCAPTURE000002')
    expect(payment.custom_fields).to be_empty
  end

  it "refreshes the order's paid total and payment status after marking a payment captured" do
    legacy_payment(response_code: 'PSPLEGACY0000005', status: 'capture_pending')
    order.update_columns(payment_total: 0)

    run_task

    expect(order.reload.payment_total).to eq(10)
    expect(order.payment_status).to eq('paid')
  end

  it 'leaves a payment as it was when migrating it fails part way' do
    payment = legacy_payment(response_code: 'PSPLEGACY0000006', status: 'capture_pending')
    allow_any_instance_of(described_class).to receive(:refresh_owner).and_raise(ActiveRecord::StatementInvalid)

    run_task

    expect(payment.reload.read_attribute(:status)).to eq('capture_pending')
    expect(payment.capture_events).to be_empty
    expect(payment.external_references).to be_empty
  end

  it 'reports without writing in a dry run' do
    payment = legacy_payment(status: 'capture_pending')

    run = run_task(dry_run: true)

    expect(payment.reload.external_references).to be_empty
    expect(payment.read_attribute(:status)).to eq('capture_pending')
    expect(run.tallies).to include('would_convert' => 1, 'would_mark_done' => 1)
  end

  it 'changes nothing on a second run' do
    payment = legacy_payment
    run_task

    expect { run_task }.not_to(change { payment.reload.updated_at })
  end
end
