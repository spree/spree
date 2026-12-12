# frozen_string_literal: true

module Spree
  class ReturnEmailSubscriber < Spree::Subscriber
    subscribes_to 'return.refunded', 'payment.refunded', 'refund.failed'

    on 'payment.refunded', :handle_confirmed_refund
    on 'refund.failed', :handle_failed_refund

    # A refund the gateway completed at once is announced here. One the
    # provider confirms later is left to its webhook.
    def handle(event)
      return if event.metadata['awaiting_provider']

      deliver(Spree::Return.find_by_prefix_id(event.payload['id']))
    end

    private

    # A provider that confirms refunds by webhook leaves them requested when
    # the return is refunded, so the email waits for its confirmation.
    def handle_confirmed_refund(event)
      return unless event.metadata['confirmed_by_provider']

      deliver_for(Spree::Refund.find_by_prefix_id(event.metadata['refund_id']))
    end

    # The provider failed one of the return's refunds: whatever else went
    # back is announced, once nothing still waits for an answer.
    def handle_failed_refund(event)
      return unless event.metadata['confirmed_by_provider']

      deliver_for(Spree::Refund.find_by_prefix_id(event.payload['id']))
    end

    def deliver_for(refund)
      deliver(refund.originator) if refund&.originator.is_a?(Spree::Return)
    end

    def deliver(return_record)
      return unless return_record
      return unless return_record.store.sends_customer_email?('spree/return_mailer/refunded_email')
      # Nothing went back yet, or a return owed nothing closed without a refund.
      return unless return_record.refund_confirmed?

      ReturnMailer.refunded_email(return_record.id).deliver_later
    end
  end
end
