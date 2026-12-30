# frozen_string_literal: true

module Spree
  # Tells the customer their request arrived, that it was approved, and that it
  # was refunded once the money has gone back: straight after the refund, or when the payment provider confirms a refund
  # it accepted first and answers later.
  class ReturnEmailSubscriber < Spree::Subscriber
    include Spree::Emails::PostSaleDelivery

    subscribes_to 'return.requested', 'return.approved', 'return.refund_completed'

    on 'return.requested', :send_requested_email
    on 'return.approved', :send_approved_email
    on 'return.refund_completed', :send_refunded_email

    private

    def send_requested_email(event)
      deliver(Spree::Return, event, 'spree/return_mailer/requested_email') { |return_record| ReturnMailer.requested_email(return_record.id) }
    end

    def send_approved_email(event)
      deliver(Spree::Return, event, 'spree/return_mailer/approved_email') { |return_record| ReturnMailer.approved_email(return_record.id) }
    end

    def send_refunded_email(event)
      deliver(Spree::Return, event, 'spree/return_mailer/refunded_email') do |return_record|
        # A refund the provider reversed after the event was published leaves nothing to announce.
        ReturnMailer.refunded_email(return_record.id) if return_record.completed_refunded_total.positive?
      end
    end
  end
end
