# frozen_string_literal: true

module Spree
  class ReturnEmailSubscriber < Spree::Subscriber
    subscribes_to 'return.refunded', 'payment.refunded'

    on 'payment.refunded', :handle_confirmed_refund

    def handle(event)
      deliver(Spree::Return.find_by_prefix_id(event.payload['id']))
    end

    private

    # A provider that confirms refunds by webhook leaves them requested when
    # the return is refunded, so the email waits for its confirmation. A
    # refund the gateway completed at once is announced by return.refunded.
    def handle_confirmed_refund(event)
      return unless event.metadata['confirmed_by_provider']

      refund = Spree::Refund.find_by_prefix_id(event.metadata['refund_id'])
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
