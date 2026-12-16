module Spree
  module Invoices
    # Issues an invoice, receipt or credit note for an order the store itself
    # invoices: takes the next number of the business entity's series, renders
    # the PDF and saves the invoice, in one transaction so a failure skips no
    # number (docs/plans/6.1-invoices-and-receipts.md, Decisions 13 and 14).
    class Generate < Spree::Workflow
      include Spree::Orders::RefusesImported

      # @param order [Spree::Order]
      # @param kind [String, nil] invoice | receipt | credit_note; when nil,
      #   what the business entity gives this buyer (BusinessEntity#document_kind_for)
      # @param original_invoice [Spree::Invoice, nil] what a credit note
      #   corrects; the order's invoice or receipt when nil
      # @param amount [BigDecimal, nil] the gross amount a credit note credits;
      #   what is left to credit when nil. Ignored with a `refund`, whose
      #   amount is worked out from it instead
      # @param refund [Spree::Refund, Spree::StoreCredit, nil] money given
      #   back, to a payment or as store credit, that a credit note answers.
      #   It credits only what the documents still charge beyond what the
      #   buyer has paid, and gets one credit note however often it is asked.
      # @param order_change [Spree::OrderChange, nil] the confirmed change a
      #   credit note or reissued document answers
      # @param invoice_request [Spree::InvoiceRequest, nil] the company an
      #   invoice names; the order's own request when nil
      # @param issued_by [Object, nil] the admin user who asked for it
      # @return [Spree::ServiceModule::Result] the invoice on success
      def perform(order:, kind: nil, original_invoice: nil, amount: nil, refund: nil, order_change: nil, invoice_request: nil,
                  issued_by: nil)
        super
        @issuer = Spree::Invoice.issuer_for(order)
        @kind_argument = kind
        @kind = resolve_kind
        # Text that is not a number becomes zero, which the amount check refuses.
        @amount = amount.presence && (BigDecimal(amount.to_s, exception: false) || 0.to_d)

        step :ensure_issuable
        # A first look without the lock refuses the usual repeat, a refund
        # announced twice, before storage is asked for anything.
        step :ensure_not_issued
        @standing = nil
        # Read from storage before the locks below are taken, so a slow
        # download holds up no other order's number.
        @logo = Spree::Invoices::BuildDocument.logo_for(order.store)

        # Uncached: a job or request runs with the query cache on, which would
        # answer the checks below with the reads made before the lock, and
        # miss what another worker issued while this one waited.
        invoice = ApplicationRecord.uncached do
          ApplicationRecord.transaction do
            # Two requests for one order wait here, so the second sees what
            # the first issued. Reloaded, so the total read below is the one
            # a change confirmed while this one waited left behind.
            order.reload(lock: true)
            # The reload reads the market afresh, and the invoice is saved
            # with the issuer it names now, so number and render as that one,
            # and issue the kind that one gives when the caller named none.
            @issuer = Spree::Invoice.issuer_for(order)
            @kind = resolve_kind
            step :ensure_issuable
            step :ensure_not_issued
            step :resolve_original
            step :ensure_issuer_complete
            step :resolve_amount
            step :create_invoice
          end
        end

        success(invoice)
      ensure
        # The PDF is stored before its invoice is saved; one whose invoice was
        # not saved is removed.
        @blob.service.delete(@blob.key) if @blob && invoice.nil?
      end

      private

      attr_reader :issuer, :kind_argument

      # The kind asked for, or a credit note for a refund, or what the issuer
      # gives this buyer.
      def resolve_kind
        kind_argument.presence || (refund ? 'credit_note' : issuer.try(:document_kind_for, order))
      end

      # The buyer's request, open or answered: an invoice issued again after
      # its predecessor was credited still names the company the buyer gave.
      def invoice_request
        @invoice_request ||= order.invoice_requests.order(:id).last
      end

      def standing
        @standing ||= Spree::Invoice.standing_for(order)
      end

      def ensure_issuable
        refuse_imported(order)
        refuse(:order_not_placed) unless order.completed?
        refuse(:no_business_entity) if issuer.nil?
        refuse(:seller_invoices_order) unless issuer.is_a?(Spree::BusinessEntity)
        refuse(:no_consumer_document) if kind.nil?
        refuse(:kind_invalid) unless Spree::Invoice::KINDS.include?(kind)
      end

      # One standing invoice per order, a receipt only while nothing else
      # stands, and one credit note per refund or order change.
      def ensure_not_issued
        taken = case kind
                when 'invoice' then standing.any? { |document| document.kind == 'invoice' }
                when 'receipt' then standing.any?
                else answered_already?
                end
        refuse(:already_issued) if taken
      end

      # Any document of the order counts, not only its credit notes: the
      # document issued for a change is not then credited for that change.
      # Queried here, under the lock, whatever the caller had loaded.
      def answered_already?
        answered = { 'refund_id' => refund&.prefixed_id, 'order_change_id' => order_change&.prefixed_id }.compact
        return false if answered.empty?

        order.invoices.where.not(metadata: nil).any? { |document| answered.any? { |key, id| document.metadata[key] == id } }
      end

      # An invoice replaces the order's receipt; a credit note corrects the
      # order's invoice, or its receipt when it has no invoice. A correction
      # is issued by whoever issued the original, even when the market has
      # since moved to another business entity.
      def resolve_original
        @original = case kind
                    when 'invoice' then standing.reverse.find { |document| document.kind == 'receipt' }
                    when 'credit_note' then standing_original
                    end
        refuse(order.invoices.sale_documents.exists? ? :nothing_left_to_credit : :nothing_to_correct) if kind == 'credit_note' && @original.nil?
        return if @original.nil?

        @issuer = @original.issuer
        refuse(:seller_invoices_order) unless issuer.is_a?(Spree::BusinessEntity)
      end

      # The document asked for is read again under the lock, with the credit
      # notes it has by now. A receipt an invoice replaced no longer stands:
      # it is corrected through that invoice.
      def standing_original
        return standing.find { |document| document == original_invoice } if original_invoice

        standing.reverse.find { |document| document.kind == 'invoice' } || standing.last
      end

      # A document is never withdrawn, so one missing what the law requires
      # of its issuer is never issued.
      def ensure_issuer_complete
        missing = issuer.missing_details_for(kind)
        return if missing.empty?

        details = missing.map { |detail| I18n.t(detail, scope: 'spree.invoices.missing_details') }
        refuse(:business_entity_incomplete, name: issuer.name, details: details.to_sentence)
      end

      # A credit note credits what is left to credit, the same rule an upload
      # meets (Spree::Invoice.creditable_total): all of it unless an amount or
      # a refund is given.
      def resolve_amount
        return unless kind == 'credit_note'

        left = Spree::Invoice.creditable_total(order, original: @original)
        refuse(:nothing_left_to_credit) unless left.positive?

        @amount = refund_amount(left) if refund
        @amount = amount ? Spree::Money::Rounding.to_currency(amount, order.currency) : left
        refuse(:amount_invalid) unless amount.finite? && amount.positive? && amount <= left
      end

      # The part of a refund the documents still charge for. The documents
      # should charge the order's total, or what the buyer kept paid when
      # that is less; a refund that settles an order change already
      # corrected credits nothing more.
      def refund_amount(left)
        captured, _authorized, refunded = Spree.order_update_statuses_service.new.money_for(order)
        charged = standing.sum(0.to_d, &:remaining_total)
        excess = charged - [order.total, captured - refunded].min
        refuse(:refund_already_credited) unless excess.positive?

        [refund.amount, excess, left].min
      end

      def create_invoice
        result = Spree.invoice_create_workflow.call(
          parent: order, attributes: attributes, uploaded_by: issued_by, source: 'generated', issuer: issuer
        )
        failure(result.value, result.error) if result.failure?

        # A reissued invoice answers the request its predecessor did, so the
        # documents that follow still name the company the buyer gave.
        invoice_request.fulfill!(result.value) if kind == 'invoice' && invoice_request&.fulfilled?
        result.value
      rescue Spree::Invoices::PdfRenderer::UnsupportedText => e
        refuse(:unsupported_characters, characters: e.message)
      end

      def attributes
        issued_on = Spree::Invoice.store_date(order.store)
        number = Spree::InvoiceSequence.next_number(business_entity: issuer, kind: kind, date: issued_on)
        document = Spree::Invoices::BuildDocument.new(
          order: order, issuer: issuer, kind: kind, number: number, issued_on: issued_on, original: @original,
          amount: amount, invoice_request: kind == 'credit_note' ? @original.invoice_request : (invoice_request if kind == 'invoice'),
          logo: @logo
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
          tax_total: document.tax_total, tax_summary: document.tax_summary.map { |row| summary_row(row) },
          issuer_tax_identifiers: document.issuer.tax_ids.map { |tax_id| { 'kind' => tax_id.kind, 'value' => tax_id.value } },
          original_invoice: @original, file: @blob,
          metadata: { 'refund_id' => refund&.prefixed_id, 'order_change_id' => order_change&.prefixed_id }.compact.presence
        }
      end

      # Amounts as strings, so JSON keeps every decimal.
      def summary_row(row)
        { 'tax_rate' => row.tax_rate.to_s, 'reason' => row.reason, 'net' => row.net.to_s, 'tax' => row.tax.to_s,
          'total' => row.total.to_s }
      end

      def refuse(key, **)
        failure(nil, I18n.t(key, scope: 'spree.invoices.errors', **))
      end
    end
  end
end
