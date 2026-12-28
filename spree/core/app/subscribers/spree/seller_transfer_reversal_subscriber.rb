# frozen_string_literal: true

module Spree
  # Takes back part of a seller's earning when their order is refunded.
  #
  # Hangs off the money given back rather than off returns, exchanges or
  # claims individually: every one of those gives it back as a refund to the
  # payment or as store credit, so listening to those two covers all three.
  #
  # Store credit writes no refund row, so the credit that names the order it
  # refunds is heard directly. The marketplace owes the customer that money
  # all the same, and the seller's goods are what it was given back for.
  #
  # Only money that went back is taken from the seller. A refund whose
  # provider answers later is created requested, so it is reversed when it
  # completes: payment.refunded names that refund in its metadata. The
  # workflow is keyed on the refund, so hearing a refund twice reverses it once.
  #
  # Nor does a refund of a payment Spree returned as unapplied: that money
  # paid for nothing, and the order it sat on still reads paid.
  #
  # A refund on an order that never shipped reverses nothing, because nothing
  # was credited — the workflow answers that case by doing nothing rather than
  # by failing.
  class SellerTransferReversalSubscriber < Spree::Subscriber
    subscribes_to 'refund.created', 'payment.refunded', 'store_credit.created'

    def handle(event)
      return reverse_for_store_credit(event) if event.name == 'store_credit.created'

      refunds_for(event).each do |refund|
        # Returning a payment Spree never kept gives back no seller's earning.
        next if refund.payment.unapplied?

        order = refund.order
        next if order.nil? || order.seller_id.blank?

        Spree.seller_transfer_reverse_workflow.call(order: order, amount: refund.amount, refund: refund)
      end
    end

    private

    def reverse_for_store_credit(event)
      store_credit = Spree::StoreCredit.find_by_prefix_id(event.payload['id'])
      order = store_credit&.refunded_order
      return if order.nil? || order.seller_id.blank?

      Spree.seller_transfer_reverse_workflow.call(order: order, amount: store_credit.amount, store_credit: store_credit)
    end

    def refunds_for(event)
      refund_id = event.name == 'payment.refunded' ? event.metadata['refund_id'] : event.payload['id']
      refund = Spree::Refund.find_by_prefix_id(refund_id) if refund_id.present?
      refund&.completed? ? [refund] : []
    end
  end
end
