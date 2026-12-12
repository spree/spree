module SpreeKlaviyo
  # Sends Return Refunded for each refund of a return, as Spree's refund email
  # is sent: skipped when nothing was refunded, and held back while the
  # provider has yet to confirm a refund.
  class ReturnSubscriber < Spree::Subscriber
    subscribes_to 'return.refunded', 'payment.refunded', 'refund.failed'

    on 'payment.refunded', :handle_confirmed_refund
    on 'refund.failed', :handle_failed_refund

    # A refund the provider confirms later is left to its webhook.
    def handle(event)
      return if event.metadata['awaiting_provider']

      track(Spree::Return.find_by_prefix_id(event.payload['id']), event)
    end

    private

    def handle_confirmed_refund(event)
      return unless event.metadata['confirmed_by_provider']

      track_for(Spree::Refund.find_by_prefix_id(event.metadata['refund_id']), event)
    end

    # The provider failed one of the return's refunds: whatever else went
    # back is tracked, once nothing still waits for an answer.
    def handle_failed_refund(event)
      return unless event.metadata['confirmed_by_provider']

      track_for(Spree::Refund.find_by_prefix_id(event.payload['id']), event)
    end

    def track_for(refund, event)
      track(refund.originator, event) if refund&.originator.is_a?(Spree::Return)
    end

    def track(return_record, event)
      integration = return_record && Spree::Integrations::Klaviyo.active_for(return_record.store)
      return if integration.nil? || !return_record.refund_confirmed?

      SpreeKlaviyo::TrackEventJob.perform_later(
        integration, return_record, 'return_refunded',
        event_id: event.id, published_at: event.created_at
      )
    end
  end
end
