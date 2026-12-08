# frozen_string_literal: true

module Spree
  # Takes back part of a seller's earning when their order is refunded.
  #
  # Returns, exchanges and claims give money back in one of two ways: a refund
  # to what paid, or store credit naming the order. Both are heard here, so
  # one listener covers all three whichever way the customer was paid.
  #
  # Only money that went back is taken from the seller. A refund whose
  # provider answers later is created requested, so it is reversed when it
  # completes: payment.refunded names that refund in its metadata. The
  # workflow is keyed on the refund or the credit, so hearing one twice
  # reverses it once.
  #
  # Nor does a refund of a payment Spree returned as unapplied: that money
  # paid for nothing, and the order it sat on still reads paid.
  #
  # A refund on an order that never shipped reverses nothing, because nothing
  # was credited — the workflow answers that case by doing nothing rather than
  # by failing. Credit issued before then is taken off when the earning is
  # written ({Spree::SellerTransfers::Create}).
  class SellerTransferReversalSubscriber < Spree::Subscriber
    subscribes_to 'refund.created', 'payment.refunded', 'store_credit.created'

    on 'refund.created', :reverse_refund
    on 'payment.refunded', :reverse_refund
    on 'store_credit.created', :reverse_store_credit

    private

    def reverse_refund(event)
      refunds_for(event).each do |refund|
        # Returning a payment Spree never kept gives back no seller's earning.
        next if refund.payment.unapplied?

        order = refund.order
        next if order.nil? || order.seller_id.blank?

        Spree.seller_transfer_reverse_workflow.call(order: order, amount: refund.amount, refund: refund)
      end
    end

    def reverse_store_credit(event)
      credit = Spree::StoreCredit.find_by_prefix_id(event.payload['id'])
      order = credit&.refunded_order
      return if order.nil? || order.seller_id.blank?

      Spree.seller_transfer_reverse_workflow.call(order: order, amount: credit.amount, store_credit: credit)
    end

    def refunds_for(event)
      refund_id = event.name == 'payment.refunded' ? event.metadata['refund_id'] : event.payload['id']
      refund = Spree::Refund.find_by_prefix_id(refund_id) if refund_id.present?
      refund&.completed? ? [refund] : []
    end
  end
end
