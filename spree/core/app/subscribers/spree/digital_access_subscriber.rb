module Spree
  # An order that has given all its money back grants no downloads. A partial
  # refund keeps access; a refunded return revokes its own units in
  # Spree::Returns::Refund, and a cancel in Spree::Orders::Cancel.
  class DigitalAccessSubscriber < Spree::Subscriber
    # Synchronous, so access is gone by the time the refund's response is
    # rendered and a merchant cannot restore a link before the revoke lands.
    subscribes_to 'order.refunded', async: false

    def handle(event)
      Spree::Order.find_by_prefix_id(event.payload['id'])&.digital_links&.revoke_all!
    end
  end
end
