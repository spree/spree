require 'spec_helper'
require 'spree/upgrade'

RSpec.describe SpreeStripe::MaintenanceTasks::AddRefundWebhookEvents do
  use_record_fixtures

  let(:task) { described_class.new }
  let(:store) { @default_store }
  let(:credentials) { { webhook_endpoint_id: 'we_1', webhook_signing_secret: 'whsec_1' } }
  let(:gateway) do
    SpreeStripe::Gateway.create!(
      name: 'Stripe 1',
      preferences: { publishable_key: 'pk_test_1234567890', secret_key: 'sk_test_1234567890', **credentials },
      store: store
    )
  end
  let(:old_events) { SpreeStripe::Gateway::Webhooks::SUPPORTED_EVENTS - SpreeStripe::Gateway::Webhooks::REFUND_EVENTS }
  let(:endpoint) { Stripe::StripeObject.construct_from(id: 'we_1', url: endpoint_url, status: 'enabled', enabled_events: old_events) }
  let(:endpoint_url) { gateway.webhook_url }

  before do
    allow(Stripe::WebhookEndpoint).to receive(:retrieve).with('we_1', anything).and_return(endpoint)
    allow(Stripe::WebhookEndpoint).to receive(:update).and_return(endpoint)
  end

  it 'is offered by the 6.2 upgrade where the gem is installed' do
    step = Spree::Upgrade.find_step('add_stripe_refund_webhook_events')

    expect(step).to include('task_class' => described_class.name, 'optional' => true)
    expect(Spree::Upgrade.available?(step)).to be(true)
  end

  it 'subscribes the registered endpoint and keeps its signing secret' do
    expect(Stripe::WebhookEndpoint).not_to receive(:create)
    task.process(gateway)

    expect(Stripe::WebhookEndpoint).to have_received(:update).
      with('we_1', { enabled_events: match_array(SpreeStripe::Gateway::Webhooks::SUPPORTED_EVENTS) }, anything).once
    expect(gateway.reload.preferred_webhook_signing_secret).to eq('whsec_1')
    expect(task.tallies).to eq('updated' => 1)
  end

  context 'when the endpoint was registered under an earlier store URL' do
    let(:endpoint_url) { 'https://old-domain.example/webhooks' }

    it 'subscribes it and counts it for a check' do
      task.process(gateway)

      expect(Stripe::WebhookEndpoint).to have_received(:update).with('we_1', anything, anything)
      expect(task.tallies).to eq('updated' => 1, 'endpoint_url_differs' => 1)
    end
  end

  it 'counts an endpoint disabled in Stripe for a check' do
    endpoint.status = 'disabled'
    task.process(gateway)

    expect(task.tallies).to eq('updated' => 1, 'endpoint_disabled' => 1)
  end

  describe 'refunds still requested' do
    let(:order) { spree_orders(:draft) }
    let(:payment) do
      create_payment(order: order, amount: order.total, status: 'completed', response_code: 'pi_1', payment_method: gateway)
    end
    let!(:refund) do
      create_refund(payment: payment, amount: 1, transaction_id: 're_1').tap { |refund| refund.update_columns(status: 'requested') }
    end

    def answer(status, **attributes)
      allow(Stripe::Refund).to receive(:retrieve).with('re_1', gateway.api_options).
        and_return(Stripe::Refund.construct_from(id: 're_1', status: status, metadata: {}, **attributes))
    end

    it 'completes one Stripe has made since' do
      answer('succeeded')
      perform_enqueued_jobs { task.process(gateway) }

      expect(refund.reload).to be_completed
      expect(task.tallies).to include('refund_settled' => 1)
    end

    it 'fails one Stripe has failed since, with its reason' do
      answer('failed', failure_reason: 'insufficient_funds')
      perform_enqueued_jobs { task.process(gateway) }

      expect(refund.reload).to have_attributes(status: 'failed', failure_reason: 'insufficient_funds')
    end

    it 'leaves one still pending at Stripe' do
      answer('pending')
      perform_enqueued_jobs { task.process(gateway) }

      expect(refund.reload).to be_requested
      expect(task.tallies).to include('refund_still_pending' => 1)
    end

    it 'reports one Stripe cannot find and goes on' do
      allow(Stripe::Refund).to receive(:retrieve).and_raise(Stripe::InvalidRequestError.new('No such refund', 'id'))
      expect(Rails.error).to receive(:report).
        with(Stripe::InvalidRequestError, hash_including(context: { payment_method_id: gateway.id, refund_id: refund.id }))
      task.process(gateway)

      expect(task.tallies).to include('refund_failed_to_check' => 1)
    end

    it 'only counts them in a dry run' do
      allow(task).to receive(:dry_run?).and_return(true)
      expect(Stripe::Refund).not_to receive(:retrieve)
      task.process(gateway)

      expect(task.tallies).to eq('would_update' => 1, 'would_check_refund' => 1)
    end
  end

  it 'changes nothing in a dry run' do
    allow(task).to receive(:dry_run?).and_return(true)
    task.process(gateway)

    expect(Stripe::WebhookEndpoint).not_to have_received(:update)
    expect(task.tallies).to eq('would_update' => 1)
  end

  it 'reports a gateway whose key Stripe refuses and counts it as failed' do
    allow(Stripe::WebhookEndpoint).to receive(:retrieve).and_raise(Stripe::AuthenticationError.new('Invalid API Key'))
    expect(Rails.error).to receive(:report).
      with(Stripe::AuthenticationError, hash_including(context: { payment_method_id: gateway.id }, source: 'spree_stripe'))
    task.process(gateway)

    expect(task.tallies).to eq('failed' => 1)
  end

  context 'when the gateway has no registered endpoint' do
    let(:credentials) { {} }

    it 'leaves it alone' do
      task.process(gateway)

      expect(Stripe::WebhookEndpoint).not_to have_received(:retrieve)
      expect(task.tallies).to eq('not_registered' => 1)
    end
  end
end
