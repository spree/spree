# frozen_string_literal: true

module Spree
  # Tells the customer their return was refunded once the money has gone back:
  # straight after the refund, or when the payment provider confirms a refund
  # it accepted first and answers later.
  class ReturnEmailSubscriber < Spree::Subscriber
    subscribes_to 'return.refund_completed'

    def handle(event)
      return_record = Spree::Return.find_by_prefix_id(event.payload['id'])
      return unless return_record
      return unless return_record.store.sends_customer_email?('spree/return_mailer/refunded_email')
      # A refund the provider reversed after the event was published leaves nothing to announce.
      return unless return_record.completed_refunded_total.positive?

      ReturnMailer.refunded_email(return_record.id).deliver_later
    end
  end
end
