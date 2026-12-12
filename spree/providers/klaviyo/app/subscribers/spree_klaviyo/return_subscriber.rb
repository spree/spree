module SpreeKlaviyo
  # Sends Return Refunded when Spree's refund email is sent: once the money
  # has gone back, which a provider that answers later confirms by webhook.
  class ReturnSubscriber < Spree::Subscriber
    subscribes_to 'return.refund_completed'

    def handle(event)
      return_record = Spree::Return.find_by_prefix_id(event.payload['id'])
      integration = return_record && Spree::Integrations::Klaviyo.active_for(return_record.store)
      # A refund the provider reversed after the event was published leaves nothing to track.
      return if integration.nil? || !return_record.completed_refunded_total.positive?

      SpreeKlaviyo::TrackEventJob.perform_later(
        integration, return_record, 'return_refunded',
        event_id: event.id, published_at: event.created_at
      )
    end
  end
end
