# frozen_string_literal: true

module Spree
  class OrderEmailSubscriber < Spree::Subscriber
    subscribes_to 'order.placed', 'order.canceled', 'order.resend_confirmation_email', 'order.lookup_requested'

    on 'order.placed', :send_confirmation_email
    on 'order.canceled', :send_cancel_email
    on 'order.resend_confirmation_email', :resend_confirmation_email
    on 'order.lookup_requested', :send_lookup_email

    private

    def send_confirmation_email(event)
      order = find_order(event)
      return unless order

      send_customer_confirmation(order, event)
      send_store_owner_notification(order)
    end

    def send_customer_confirmation(order, event)
      return if order.confirmation_delivered?
      return if event.metadata['notify_customer'] == false
      return unless order.store.sends_customer_email?('spree/order_mailer/confirm_email')

      OrderMailer.confirm_email(order.id).deliver_later
      order.update_column(:confirmation_delivered, true)
    end

    # An admin resends from an order, because an order is what they are looking
    # at. On a split checkout the document to send is still the purchase's —
    # sending this child's would put back the partial confirmation the group
    # email exists to replace.
    def resend_confirmation_email(event)
      order = find_order(event)
      return unless order
      if order.grouped?
        # Published from this job, so it names who asked for the resend itself.
        return Spree::Current.set(actor: event.actor) { order.order_group.publish_event('order_group.resend_confirmation_email') }
      end

      return unless order.store.sends_customer_email?('spree/order_mailer/confirm_email')

      # The timeline names who asked for the resend.
      OrderMailer.with(sent_by: event.metadata.slice('actor_id', 'actor_type')).confirm_email(order.id, true).deliver_later
      order.update_column(:confirmation_delivered, true)
    end

    def send_cancel_email(event)
      order = find_order(event)
      return unless order
      return if event.metadata['notify_customer'] == false

      return unless order.store.sends_customer_email?('spree/order_mailer/cancel_email')

      OrderMailer.cancel_email(order.id).deliver_later
    end

    # "Find my order": the link goes to the address the order was placed with.
    def send_lookup_email(event)
      order = find_order(event)
      return unless order
      return unless order.store.sends_customer_email?('spree/order_mailer/lookup_email')

      OrderMailer.lookup_email(order.id).deliver_later
    end

    def send_store_owner_notification(order)
      # A divided checkout tells the store about the purchase once, from the
      # group, rather than once per seller order.
      return if order.grouped?
      return if order.store_owner_notification_delivered?
      return if order.store.new_order_notifications_email.blank?

      OrderMailer.store_owner_notification_email(order.id).deliver_later
      order.update_column(:store_owner_notification_delivered, true)
    end

    def find_order(event)
      order_id = event.payload['id']
      Spree::Order.find_by_prefix_id(order_id)
    end
  end
end
