# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::AgentOrderWebhookJob, type: :job do
  use_record_fixtures

  let(:order) { spree_orders(:placed) }
  let(:deliver) { Spree::AgentOrderWebhooks::Deliver }

  before { allow(Rails.error).to receive(:report) }

  it "delivers in the purchase's store" do
    store = nil
    allow(deliver).to receive(:call) { store = Spree::Current.store }

    described_class.perform_now(order, 'evt-1', 1)

    expect(deliver).to have_received(:call).with(purchase: order, event_id: 'evt-1', occurred_at: 1)
    expect(store).to eq(order.store)
  end

  it 'delivers nothing once webhooks are turned off' do
    allow(deliver).to receive(:call)
    allow(Spree::Api::Config).to receive(:webhooks_enabled).and_return(false)

    described_class.perform_now(order, 'evt-1', 1)

    expect(deliver).not_to have_received(:call)
  end

  it 'tries a failed delivery five times, then reports it' do
    allow(deliver).to receive(:call).and_raise(deliver::Failed, 'The agent failed (500)')

    perform_enqueued_jobs { described_class.perform_later(order, 'evt-1', 1) }

    expect(deliver).to have_received(:call).exactly(5).times
    expect(Rails.error).to have_received(:report).once.
      with(an_instance_of(deliver::Failed), hash_including(source: 'spree.agent_order_webhooks'))
  end

  it 'does not try a refused address again' do
    allow(deliver).to receive(:call).and_raise(deliver::Refused, 'Private address')

    perform_enqueued_jobs { described_class.perform_later(order, 'evt-1', 1) }

    expect(deliver).to have_received(:call).once
    expect(Rails.error).to have_received(:report).once
  end
end
