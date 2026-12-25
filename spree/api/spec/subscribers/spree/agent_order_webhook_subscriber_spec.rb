# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::AgentOrderWebhookSubscriber, type: :job do
  use_record_fixtures

  let(:order) { spree_orders(:ready_to_ship) }
  let(:fulfillment) { order.fulfillments.first }

  before do
    Spree::Order.where(id: order.id).update_all(cart_id: spree_carts(:filled).id, agent_profile_url: 'https://agent.example/profile')
    order.reload
  end

  def report(name, record)
    event = Spree::Event.new(name: name, store_id: order.store_id, payload: { id: record.prefixed_id })
    described_class.new.call(event)
    event
  end

  it 'is registered' do
    expect(Spree.subscribers.map(&:to_s)).to include(described_class.name)
  end

  it "queues a delivery on the agents' own queue, whatever record the event is about" do
    { 'order.updated' => order, 'fulfillment.fulfilled' => fulfillment, 'line_item.updated' => order.line_items.first }.each do |name, record|
      event = nil
      expect { event = report(name, record) }.to have_enqueued_job(Spree::AgentOrderWebhookJob).on_queue(Spree.queues.agent_webhooks.to_s)
      expect(Spree::AgentOrderWebhookJob).to have_been_enqueued.with(order, event.id, event.created_at.to_i)
    end
  end

  it "reports a seller's order as the purchase it belongs to" do
    group = Spree::OrderGroup.create!(store: order.store, cart_id: order.cart_id, number: 'R900100', currency: 'USD', token: 'group_token')
    order.update_columns(order_group_id: group.id, cart_id: nil)

    expect { report('fulfillment.updated', fulfillment) }.
      to have_enqueued_job(Spree::AgentOrderWebhookJob).with(group, anything, anything)
  end

  it 'leaves alone an order no agent started, a draft, and an installation with webhooks off' do
    expect { report('order.updated', spree_orders(:placed)) }.not_to have_enqueued_job(Spree::AgentOrderWebhookJob)

    allow(Spree::Api::Config).to receive(:webhooks_enabled).and_return(false)
    expect { report('order.updated', order) }.not_to have_enqueued_job(Spree::AgentOrderWebhookJob)

    allow(Spree::Api::Config).to receive(:webhooks_enabled).and_return(true)
    order.update_columns(completed_at: nil)
    expect { report('order.updated', order) }.not_to have_enqueued_job(Spree::AgentOrderWebhookJob)
  end
end
