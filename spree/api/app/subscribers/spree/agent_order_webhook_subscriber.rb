# frozen_string_literal: true

module Spree
  # Reports a change to an order that began in a shopping agent to that agent
  # (docs/plans/6.2-store-mcp-and-ucp.md). It listens to the events the
  # merchant's webhooks are sent for, but queues a delivery of its own, so an
  # agent's failing endpoint never touches {Spree::WebhookEventSubscriber}'s.
  #
  # One action publishes several of these events. The job sends the purchase as
  # it stands and skips one it already sent, so no event has to be singled out.
  class AgentOrderWebhookSubscriber < Spree::Subscriber
    RECORDS = {
      'order' => 'Spree::Order',
      'order_group' => 'Spree::OrderGroup',
      'order_change' => 'Spree::OrderChange',
      'line_item' => 'Spree::LineItem',
      'fulfillment' => 'Spree::Fulfillment',
      'delivery' => 'Spree::Delivery'
    }.freeze

    subscribes_to 'order.placed', 'order.updated', 'order.canceled', 'order.fulfilled', 'order.delivered',
                  'order_group.completed', 'order_change.confirmed',
                  'line_item.created', 'line_item.updated',
                  'fulfillment.created', 'fulfillment.updated', 'fulfillment.fulfilled', 'fulfillment.delivered', 'fulfillment.canceled',
                  'delivery.created', 'delivery.updated'

    def handle(event)
      return unless Spree::Api::Config.webhooks_enabled

      purchase = purchase_for(event)
      return unless purchase && Spree::AgentOrderWebhooks::Snapshot.new(purchase).reportable?

      Spree::AgentOrderWebhookJob.perform_later(purchase, event.id, event.created_at.to_i)
    end

    private

    # A checkout divided between sellers is one purchase to the agent.
    def purchase_for(event)
      record = RECORDS.fetch(event.resource_type).constantize.find_by_prefix_id(event.payload['id'])
      record = record.owner if record.is_a?(Spree::Delivery)
      record = record.order if record.respond_to?(:order)

      case record
      when Spree::OrderGroup then record
      when Spree::Order then record.order_group || record
      end
    end
  end
end
