module Spree
  module Invoices
    # Records an invoice, receipt or credit note on an order or a seller payout
    # (docs/plans/6.1-invoices-and-receipts.md). Uploads call it with
    # `source: 'uploaded'` and `Spree::Invoices::Generate` with
    # `source: 'generated'`, so both fulfil the order's open invoice request the
    # same way.

    # An upload states its file, kind and number. An issue date it leaves out
    # is today; a supply date and totals it leaves out are the order's.
    class Create < Spree::Workflow
      include Spree::Orders::RefusesImported

      hooks :validate, :after_create

      # The invoice that was created, readable by hook handlers.
      attr_reader :invoice

      # @param parent [Spree::Order, Spree::SellerPayout]
      # @param attributes [Hash] kind, number, issued_on, totals, file (or file_signed_id)…
      # @param uploaded_by [Object, nil] the admin user, seller user or integration
      # @param source [String] uploaded | generated
      # @param issuer [Spree::BusinessEntity, Spree::Seller, nil] who the caller issues as;
      #   refused when the parent is invoiced by someone else
      # @return [Spree::ServiceModule::Result] the invoice on success
      def perform(parent:, attributes:, uploaded_by: nil, source: 'uploaded', issuer: nil)
        super

        step :ensure_order_placed
        step :build_invoice
        step :ensure_issuer
        run_hooks :validate

        ApplicationRecord.transaction do
          # Serializes with a buyer's invoice request and with order changes
          # on the same order, and with other credit notes on the same order
          # or payout, so the credit note limit (Spree::Invoice.creditable_total)
          # reads what they saved. Totals taken from the order are read again
          # from the locked row.
          if parent.is_a?(Spree::Order)
            parent.reload(lock: true)
            refresh_totals_from_order
          else
            parent.class.lock.find(parent.id)
          end
          step :save_invoice
          step :fulfil_open_request
        end

        run_hooks :after_create
        success(invoice)
      end

      private

      # A draft is not yet a sale: nothing is invoiced, receipted or credited
      # until it is placed, however the document arrives. Generating one is
      # refused the same way.
      def ensure_order_placed
        return unless parent.is_a?(Spree::Order)

        refuse_imported(parent)
        return if parent.completed?

        failure(nil, I18n.t('spree.invoices.errors.order_not_placed'))
      end

      def build_invoice
        @invoice = Spree::Invoice.new(attributes.to_h.symbolize_keys)
        invoice.assign_attributes(source: source, uploaded_by: uploaded_by)

        case parent
        when Spree::Order
          # A correction is issued by whoever issued the original, even when
          # the market has since moved to another business entity.
          invoice.assign_attributes(order: parent, issuer: invoice.original_invoice&.issuer || Spree::Invoice.issuer_for(parent))
          default_from_order
        when Spree::SellerPayout
          invoice.assign_attributes(seller_payout: parent, issuer: parent.store.default_business_entity)
        end
        invoice.store = parent.store
        invoice.currency ||= parent.currency
        invoice.issued_on ||= Spree::Invoice.store_date(parent.store)
      end

      # A credit note states its own amount: the order does not say how much
      # is corrected.
      def default_from_order
        invoice.supplied_on ||= Spree::Invoice.store_date(parent.store, parent.completed_at)
        return if invoice.credit_note? || invoice.total.present?

        @totals_from_order = { tax_total: invoice.tax_total.nil?, net_total: invoice.net_total.nil? }
        apply_totals_from_order
      end

      def apply_totals_from_order
        invoice.total = parent.total
        invoice.tax_total = parent.tax_total if @totals_from_order[:tax_total]
        invoice.net_total = invoice.total - invoice.tax_total if @totals_from_order[:net_total]
      end

      # The order may have changed between the caller loading it and the lock.
      def refresh_totals_from_order
        apply_totals_from_order if @totals_from_order
      end

      # A seller invoices their own orders; a platform-remitted seller's are
      # the store's, in the store's numbering.
      def ensure_issuer
        return failure(invoice, I18n.t('spree.invoices.errors.store_invoices_order')) if issuer && invoice.issuer != issuer
        return unless invoice.issuer.nil?

        failure(invoice, I18n.t('spree.invoices.errors.no_business_entity'))
      end

      # The unique index is the guarantee: two uploads of one number racing
      # past the validation get the same answer the validation gives.
      def save_invoice
        failure(invoice) unless invoice.save
      rescue ActiveRecord::RecordNotUnique
        invoice.errors.add(:number, :taken)
        failure(invoice)
      end

      # Any invoice of kind `invoice` answers the buyer's request, however it
      # was made.
      def fulfil_open_request
        return unless invoice.kind == 'invoice' && invoice.order

        invoice.order.invoice_requests.open.first&.fulfill!(invoice)
      end
    end
  end
end
