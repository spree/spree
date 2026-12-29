# frozen_string_literal: true

module Spree
  # Sends a customer the link that confirms their email address.
  class CustomerEmailConfirmationSubscriber < Spree::Subscriber
    subscribes_to 'customer.email_confirmation_requested'

    def handle(event)
      store = Spree::Store.find_by_prefix_id(event.payload['store_id'])
      return unless store&.sends_customer_email?('spree/customer_mailer/email_confirmation_email')

      customer = store.customers.find_by(email: event.payload['email'])
      return unless customer

      CustomerMailer.email_confirmation_email(customer, event.payload['confirmation_token'], store).deliver_later
    end
  end
end
