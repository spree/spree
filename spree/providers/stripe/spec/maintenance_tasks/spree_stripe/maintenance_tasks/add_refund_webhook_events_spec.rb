require 'spec_helper'
require 'spree/upgrade'

RSpec.describe SpreeStripe::MaintenanceTasks::AddRefundWebhookEvents do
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
  let(:endpoint) { Stripe::StripeObject.construct_from(id: 'we_1', url: 'https://old-domain.example/webhooks', enabled_events: old_events) }

  before do
    allow(Stripe::WebhookEndpoint).to receive(:retrieve).with('we_1', anything).and_return(endpoint)
    allow(Stripe::WebhookEndpoint).to receive(:update).and_return(endpoint)
  end

  it 'is offered by the 6.2 upgrade where the gem is installed' do
    step = Spree::Upgrade.find_step('add_stripe_refund_webhook_events')

    expect(step).to include('task_class' => described_class.name, 'optional' => true)
    expect(Spree::Upgrade.available?(step)).to be(true)
  end

  it 'subscribes the registered endpoint, even under an earlier store URL, and keeps its signing secret' do
    expect(Stripe::WebhookEndpoint).not_to receive(:create)
    task.process(gateway)

    expect(Stripe::WebhookEndpoint).to have_received(:update).
      with('we_1', { enabled_events: match_array(SpreeStripe::Gateway::Webhooks::SUPPORTED_EVENTS) }, anything).once
    expect(gateway.reload.preferred_webhook_signing_secret).to eq('whsec_1')
    expect(task.tallies).to eq('updated' => 1)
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
