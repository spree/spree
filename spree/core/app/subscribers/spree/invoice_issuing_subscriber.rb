module Spree
  # Issues documents by itself for stores that turned on `auto_issue_invoices`:
  # a receipt or an invoice when an order is paid, the invoice a buyer asks
  # for, a credit note when a refund completes, and a credit note and a new
  # document when a confirmed change moves the order's total
  # (docs/plans/6.1-invoices-and-receipts.md).
  class InvoiceIssuingSubscriber < Spree::Subscriber
    subscribes_to 'order.placed', 'order.paid', 'order.invoice_requested', 'refund.created', 'payment.refunded',
                  'store_credit.created', 'order_change.confirmed'

    on 'order.placed', :issue_for_paid_order
    on 'order.paid', :issue_for_paid_order
    on 'order.invoice_requested', :issue_requested_invoice
    on 'refund.created', :issue_credit_note
    on 'payment.refunded', :issue_credit_note
    on 'store_credit.created', :issue_credit_note_for_store_credit
    on 'order_change.confirmed', :reissue_for_changed_order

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

      credit(order, refund)
    end

    # Money a return, claim or exchange gives back as store credit writes no
    # refund, only credit naming the order.
    def issue_credit_note_for_store_credit(event)
      credit = Spree::StoreCredit.find_by_prefix_id(event.payload['id'])
      order = credit&.refunded_order
      credit(order, credit) if order
    end

    # An invoice is never edited, so a change to an invoiced order credits
    # the document in full and issues the order as it now stands.
    def reissue_for_changed_order(event)
      order_change = Spree::OrderChange.find_by_prefix_id(event.payload['id'])
      order = order_change&.order
      return if order.nil? || order_change.balance_delta.to_d.zero?

      answering = order.invoices.select { |document| document.metadata&.dig('order_change_id') == order_change.prefixed_id }
      # The change has its new document, when its event is heard again,
      # however much later.
      return if answering.any? { |document| !document.credit_note? }

      # A credit note with no new document is an earlier attempt that
      # stopped between the two, and is finished here.
      credited = answering.filter_map(&:original_invoice)
      standing = Spree::Invoice.standing_for(order)
      standing.select(&:generated?).each do |document|
        credited << document if issue(order, kind: 'credit_note', original_invoice: document, order_change: order_change)
      end
      credited.each do |document|
        issue(order, kind: document.kind, order_change: order_change, invoice_request: document.invoice_request)
      end
      return if credited.any? || standing.any?

      # A document that charged nothing has nothing to credit, so an order
      # that now has a total is only issued its document again.
      free = order.invoices.sale_documents.order(:issued_on, :id).last
      issue(order, kind: free.kind, order_change: order_change) if free&.generated? && free.total.zero?
    end

    # Only for orders Spree issued the sale document of.
    def credit(order, refund)
      return unless Spree::Invoice.standing_for(order).any?(&:generated?)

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
      result.success?
    end
  end
end
