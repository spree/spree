require 'spec_helper'
require 'spree/upgrade'

RSpec.describe SpreeStripe::MaintenanceTasks::ReportUnsettledCompletedRefunds do
  use_record_fixtures

  let(:task) { described_class.new }
  let(:gateway) do
    SpreeStripe::Gateway.create!(
      name: 'Stripe 1',
      preferences: { publishable_key: 'pk_test_1234567890', secret_key: 'sk_test_1234567890' },
      store: @default_store
    )
  end
  let(:order) { spree_orders(:draft) }
  let(:payment) do
    create_payment(order: order, amount: order.total, status: 'completed', response_code: 'pi_1', payment_method: gateway)
  end
  let!(:refund) { create_refund(payment: payment, amount: 1, transaction_id: 're_1') }

  def stripe_refund(id, status)
    Stripe::Refund.construct_from(id: id, status: status)
  end

  def stripe_page(*refunds, has_more: false)
    Stripe::ListObject.construct_from(object: 'list', data: refunds, has_more: has_more)
  end

  def answer(page, **params)
    allow(Stripe::Refund).to receive(:list).with(hash_including(params), gateway.api_options).and_return(page)
  end

  it 'is offered by the 6.2 upgrade where the gem is installed' do
    step = Spree::Upgrade.find_step('report_unsettled_stripe_refunds')

    expect(step).to include('task_class' => described_class.name, 'optional' => true)
    expect(Spree::Upgrade.available?(step)).to be(true)
  end

  it 'names a completed refund Stripe failed, and changes nothing' do
    answer(stripe_page(stripe_refund('re_1', 'failed'), stripe_refund('re_other', 'failed')))
    expect(Stripe::Refund).not_to receive(:retrieve)
    expect(Rails.logger).to receive(:info).
      with("[report_unsettled_completed_refunds] #{refund.prefixed_id} of order #{order.number}: Stripe refund re_1 " \
           "for #{refund.display_amount} is failed at Stripe but completed in Spree.")

    expect { task.process(gateway) }.not_to(change { refund.reload.attributes })
    expect(task.tallies).to eq('refunds_checked' => 1, 'stripe_failed' => 1)
  end

  it 'prints the list when run from the command line' do
    task.run = Spree::MaintenanceTaskRun.new(initiated_via: 'cli')
    answer(stripe_page(stripe_refund('re_1', 'canceled')))

    expect { task.process(gateway) }.to output(/#{refund.prefixed_id} of order #{order.number}: Stripe refund re_1/).to_stdout
    expect(task.tallies).to include('stripe_canceled' => 1)
  end

  it 'lists Stripe refunds from just before the oldest completed one' do
    refund.update_columns(created_at: Time.zone.parse('2026-01-01 12:00'))
    answer(stripe_page(stripe_refund('re_1', 'succeeded')))
    task.process(gateway)

    expect(Stripe::Refund).to have_received(:list).
      with({ created: { gte: Time.zone.parse('2026-01-01 11:00').to_i }, limit: 100 }, gateway.api_options)
    expect(task.tallies).to eq('refunds_checked' => 1)
  end

  it 'reads every page' do
    answer(stripe_page(stripe_refund('re_new', 'succeeded'), has_more: true), limit: 100)
    answer(stripe_page(stripe_refund('re_1', 'pending')), starting_after: 're_new')
    task.process(gateway)

    expect(task.tallies).to eq('refunds_checked' => 1, 'stripe_pending' => 1)
  end

  it 'names a completed refund waiting for action at Stripe' do
    answer(stripe_page(stripe_refund('re_1', 'requires_action')))
    task.process(gateway)

    expect(task.tallies).to eq('refunds_checked' => 1, 'stripe_requires_action' => 1)
  end

  it 'counts completed refunds Stripe does not list' do
    answer(stripe_page(stripe_refund('re_other', 'failed')))
    task.process(gateway)

    expect(task.tallies).to eq('refunds_checked' => 1, 'not_found_at_stripe' => 1)
  end

  it 'leaves out refunds Spree already holds as requested or failed' do
    refund.update_columns(status: 'failed')
    expect(Stripe::Refund).not_to receive(:list)
    task.process(gateway)

    expect(task.tallies).to be_empty
  end

  it 'reports a gateway whose key Stripe refuses and counts it' do
    allow(Stripe::Refund).to receive(:list).and_raise(Stripe::AuthenticationError.new('Invalid API Key'))
    expect(Rails.error).to receive(:report).
      with(Stripe::AuthenticationError, hash_including(context: { payment_method_id: gateway.id }, source: 'spree_stripe'))
    task.process(gateway)

    expect(task.tallies).to eq('refunds_checked' => 1, 'failed_to_check' => 1)
  end

  it 'asks Stripe nothing for a gateway without a secret key' do
    gateway.update_columns(preferences: gateway.preferences.merge('secret_key' => nil), secret_preferences: nil)
    expect(Stripe::Refund).not_to receive(:list)
    task.process(gateway.reload)

    expect(task.tallies).to eq('no_secret_key' => 1)
  end
end
