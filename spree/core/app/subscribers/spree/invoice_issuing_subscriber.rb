module Spree
  # Issues documents by itself for stores that turned on `auto_issue_invoices`:
  # a receipt or an invoice when an order is paid, the invoice a buyer asks
  # for, and a credit note when a refund completes
  # (docs/plans/6.1-invoices-and-receipts.md).
  class InvoiceIssuingSubscriber < Spree::Subscriber
    subscribes_to 'order.placed', 'order.paid', 'order.invoice_requested', 'refund.created', 'payment.refunded'

    on 'order.placed', :issue_for_paid_order
    on 'order.paid', :issue_for_paid_order
    on 'order.invoice_requested', :issue_requested_invoice
    on 'refund.created', :issue_credit_note
    on 'payment.refunded', :issue_credit_note

    private

    # An order paid at checkout is announced as paid before it is placed, and
    # one paid later the other way round. Whichever event comes second issues.
    def issue_for_paid_order(event)
      order = Spree::Order.find_by_prefix_id(event.payload['id'])
      return unless order&.completed? && order.paid?
      return if order.invoices.sale_documents.exists?

      # Nil for a consumer of an entity that gives consumers no document.
      kind = issuing_entity(order)&.document_kind_for(order)
      issue(order, kind: kind) if kind
    end

    def issue_requested_invoice(event)
      order = Spree::InvoiceRequest.find_by_prefix_id(event.payload['id'])&.order
      return if order.nil? || order.invoices.invoices.exists?

      issue(order, kind: 'invoice')
    end

    # Only for orders Spree issued the sale document of. A refund the gateway
    # answers at once is complete when it is created; any other is announced
    # complete on its payment. The workflow issues one credit note per refund.
    def issue_credit_note(event)
      refund_id = event.name == 'payment.refunded' ? event.metadata['refund_id'] : event.payload['id']
      refund = refund_id.presence && Spree::Refund.find_by_prefix_id(refund_id)
      order = refund&.order || refund&.payment&.order
      return unless order && refund.completed?
      return unless order.invoices.sale_documents.exists?(source: 'generated')

      issue(order, refund: refund)
    end

    # The business entity that issues the order's documents, when the store
    # issues them automatically.
    def issuing_entity(order)
      return unless order.store.prefers_auto_issue_invoices?

      issuer = Spree::Invoice.issuer_for(order)
      issuer if issuer.is_a?(Spree::BusinessEntity)
    end

    def issue(order, **)
      return if issuing_entity(order).nil?

      result = Spree.invoice_generate_workflow.call(order: order, **)
      Rails.logger.warn("[invoices] #{order.number} was not issued a document: #{result.error}") if result.failure?
    end
  end
end
