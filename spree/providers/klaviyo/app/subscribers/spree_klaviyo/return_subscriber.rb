module SpreeKlaviyo
  # Sends Return Refunded for each refund of a return, as Spree's refund email
  # is sent: skipped when nothing was refunded, and held back while the
  # provider has yet to confirm a refund.
  class ReturnSubscriber < Spree::Subscriber
    subscribes_to 'return.refunded', 'payment.refunded'

    on 'payment.refunded', :handle_confirmed_refund

    def handle(event)
      track(Spree::Return.find_by_prefix_id(event.payload['id']), event)
    end

    private

    def handle_confirmed_refund(event)
      return unless event.metadata['confirmed_by_provider']

      refund = Spree::Refund.find_by_prefix_id(event.metadata['refund_id'])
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
