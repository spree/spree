# frozen_string_literal: true

module Spree
  class CustomerEmailSubscriber < Spree::Subscriber
    subscribes_to 'customer.password_reset_requested', 'customer.email_changed'

    on 'customer.password_reset_requested', :send_password_reset_email
    on 'customer.email_changed', :send_email_changed_email

    private

    def send_password_reset_email(event)
      user = Spree.customer_class.find_by(email: event.payload['email'])
      return unless user

      store = find_store(event)
      return unless store.prefers_send_consumer_transactional_emails?

      CustomerMailer.password_reset_email(
        user,
        event.payload['reset_token'],
        store,
        redirect_url: event.payload['redirect_url']
      ).deliver_later
    end

    # Goes to the previous address, the only one the customer may still read
    # if they did not ask for the change.
    def send_email_changed_email(event)
      previous_email = event.metadata['previous_email']
      user = Spree.customer_class.find_by_prefix_id(event.payload['id'])
      return if user.nil? || previous_email.blank?

      store = Spree::Store.find_by_prefix_id(event.metadata['store_id']) || Spree::Current.store || Spree::Store.default
      return unless store.prefers_send_consumer_transactional_emails?

      CustomerMailer.email_changed_email(user, previous_email, store).deliver_later
    end

    def find_store(event)
      Spree::Store.find_by_prefix_id(event.payload['store_id']) ||
        Spree::Current.store ||
        Spree::Store.default
    end
  end
end
