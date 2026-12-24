# frozen_string_literal: true

module Spree
  # Sends a purchase to the shopping agent it began in. Each attempt sends the
  # purchase as it stands then, so a retry never reports an older state.
  class AgentOrderWebhookJob < Spree::BaseJob
    ERROR_SOURCE = 'spree.agent_order_webhooks'

    queue_as Spree.queues.agent_webhooks

    retry_on Spree::AgentOrderWebhooks::Deliver::Failed, wait: :polynomially_longer, attempts: 5 do |_job, error|
      Rails.error.report(error, handled: true, severity: :warning, source: ERROR_SOURCE)
    end

    # Waits its turn for longer than a claim left by a dead worker is kept.
    retry_on Spree::AgentOrderWebhooks::Deliver::Busy, wait: 10.seconds, attempts: 20 do |_job, error|
      Rails.error.report(error, handled: true, severity: :warning, source: ERROR_SOURCE)
    end

    discard_on Spree::AgentOrderWebhooks::Deliver::Refused, ActiveRecord::Encryption::Errors::Configuration do |_job, error|
      Rails.error.report(error, handled: true, severity: :warning, source: ERROR_SOURCE)
    end

    # @param purchase [Spree::Order, Spree::OrderGroup]
    # @param event_id [String] the event reported, the same on every attempt
    # @param occurred_at [Integer] when it happened, in seconds since the epoch
    def perform(purchase, event_id, occurred_at)
      # Asked again here, so turning webhooks off stops what is already queued.
      return unless Spree::Api::Config.webhooks_enabled

      Spree::Current.with_store(purchase.store) do
        Spree::AgentOrderWebhooks::Deliver.call(purchase: purchase, event_id: event_id, occurred_at: occurred_at)
      end
    end
  end
end
