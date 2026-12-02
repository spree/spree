module Spree
  module Invoices
    # Issues an invoice, receipt or credit note for an order the store itself
    # invoices: takes the next number of the business entity's series, renders
    # the PDF and saves the invoice, in one transaction so a failure skips no
    # number (docs/plans/6.1-invoices-and-receipts.md, Decisions 13 and 14).
    class Generate < Spree::Workflow
      # @param order [Spree::Order]
      # @param kind [String, nil] invoice | receipt | credit_note; when nil,
      #   what the business entity gives this buyer (BusinessEntity#document_kind_for)
      # @param original_invoice [Spree::Invoice, nil] what a credit note
      #   corrects; the order's invoice or receipt when nil
      # @param amount [BigDecimal, nil] the gross amount a credit note gives
      #   back; the whole order when nil
      # @param refund [Spree::Refund, nil] the refund a credit note answers:
      #   it sets the amount, and gets one credit note however often it is asked
      # @param issued_by [Object, nil] the admin user who asked for it
      # @return [Spree::ServiceModule::Result] the invoice on success
      def perform(order:, kind: nil, original_invoice: nil, amount: nil, refund: nil, issued_by: nil)
        super
        @issuer = Spree::Invoice.issuer_for(order)
        @kind = kind.presence || (refund ? 'credit_note' : issuer.try(:document_kind_for, order))
        # Text that is not a number becomes zero, which the amount check refuses.
        @amount = refund ? refund.amount : amount.presence && (BigDecimal(amount.to_s, exception: false) || 0.to_d)

        step :ensure_issuable

        invoice = ApplicationRecord.transaction do
          # Two requests for one order wait here, so the second sees what the
          # first issued.
          order.class.lock.find(order.id)
          step :ensure_not_issued
          step :resolve_original
          step :resolve_amount
          step :create_invoice
        end

        success(invoice)
      ensure
        # The PDF is stored before its invoice is saved; one whose invoice was
        # not saved is removed.
        @blob.service.delete(@blob.key) if @blob && invoice.nil?
      end

      private

      attr_reader :issuer

      def invoice_request
        return @invoice_request if defined?(@invoice_request)

        @invoice_request = order.invoice_requests.open.first
      end

      def ensure_issuable
        refuse(:order_not_placed) unless order.completed?
        refuse(:seller_invoices_order) unless issuer.is_a?(Spree::BusinessEntity)
        refuse(:no_consumer_document) if kind.nil?
        refuse(:kind_invalid) unless Spree::Invoice::KINDS.include?(kind)
      end

      # One invoice per order, a receipt only while nothing else is issued,
      # and one credit note per refund.
      def ensure_not_issued
        issued = order.invoices.sale_documents
        taken = case kind
                when 'invoice' then issued.invoices.exists?
                when 'receipt' then issued.exists?
                else refund && credit_notes.any? { |note| note.metadata&.dig('refund_id') == refund.prefixed_id }
                end
        refuse(:already_issued) if taken
      end

      # An invoice replaces the order's receipt; a credit note corrects the
      # order's invoice, or its receipt when it has no invoice. A correction
      # is issued by whoever issued the original, even when the market has
      # since moved to another business entity.
      def resolve_original
        sale_documents = order.invoices.sale_documents.order(:issued_on, :id)
        @original = case kind
                    when 'invoice' then sale_documents.where(kind: 'receipt').last
                    when 'credit_note' then original_invoice || sale_documents.invoices.last || sale_documents.last
                    end
        refuse(:nothing_to_correct) if kind == 'credit_note' && @original.nil?
        return if @original.nil?

        @issuer = @original.issuer
        refuse(:seller_invoices_order) unless issuer.is_a?(Spree::BusinessEntity)
      end

      # A credit note gives back what the order's earlier credit notes have
      # not: all of it unless an amount is given.
      def resolve_amount
        return unless kind == 'credit_note'

        left = order.total + credit_notes.sum(0.to_d, &:total)
        refuse(:nothing_left_to_credit) unless left.positive?

        @amount = amount ? Spree::Money::Rounding.to_currency(amount, order.currency) : left
        refuse(:amount_invalid) unless amount.finite? && amount.positive? && amount <= left
      end

      def credit_notes
        order.invoices.where(kind: 'credit_note')
      end

      def create_invoice
        result = Spree.invoice_create_workflow.call(
          parent: order, attributes: attributes, uploaded_by: issued_by, source: 'generated'
        )
        failure(result.value, result.error) if result.failure?

        result.value
      rescue Spree::Invoices::PdfRenderer::UnsupportedText => e
        refuse(:unsupported_characters, characters: e.message)
      end

      def attributes
        issued_on = Spree::Invoice.store_date(order.store)
        number = Spree::InvoiceSequence.next_number(business_entity: issuer, kind: kind, date: issued_on)
        document = Spree::Invoices::BuildDocument.new(
          order: order, issuer: issuer, kind: kind, number: number, issued_on: issued_on, original: @original,
          amount: amount, invoice_request: kind == 'credit_note' ? @original.invoice_request : (invoice_request if kind == 'invoice')
        ).call
        # Stored now, not when the invoice commits: whoever hears
        # `invoice.created` must find the file there.
        @blob = ActiveStorage::Blob.create_and_upload!(
          io: StringIO.new(Spree.invoice_renderer.new(document).render),
          filename: "#{number.gsub(/[^\w.-]+/, '-')}.pdf", content_type: 'application/pdf',
          service_name: Spree.private_storage_service_name
        )

        {
          kind: kind, number: number, issued_on: issued_on, supplied_on: document.supplied_on,
          currency: document.currency, total: document.total, net_total: document.net_total,
          tax_total: document.tax_total, original_invoice: @original, file: @blob,
          metadata: ({ 'refund_id' => refund.prefixed_id } if refund)
        }
      end

      def refuse(key, **)
        failure(nil, I18n.t(key, scope: 'spree.invoices.errors', **))
      end
    end
  end
end
