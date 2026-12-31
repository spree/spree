module Spree
  module Exports
    # Every invoice, receipt and credit note in the store, one per row — what
    # an accountant asks for at the end of a period.
    class Invoices < Spree::Export
      # The columns a seller's own export carries: what
      # `Spree::Api::V3::Seller::InvoiceSerializer` shows them, nothing more.
      # An allow-list, so a column added to the presenter later stays out of a
      # seller's file until someone decides it belongs there. Left out: the ids
      # the marketplace's own systems know the invoice by.
      SELLER_HEADERS = [
        'Number', 'Kind', 'Issued On', 'Supplied On', 'Issuer', 'Issuer Tax Numbers', 'Order Number', 'Seller Payout',
        'Corrects', 'Currency', 'Net Total', 'Tax Total', 'Total', 'Source', 'Sent At', 'Created At'
      ].freeze

      SELLER_OMITTED_HEADERS = (Spree::CSV::InvoicePresenter::HEADERS - SELLER_HEADERS).freeze

      # Decided once, when the export is created: the file is shared by
      # everyone in the store who can read exports, so whoever reads it later
      # must hold what its creator held (see #additional_read_permission).
      preference :includes_commission_invoices, :boolean, default: false

      before_create do
        self.preferred_includes_commission_invoices = user.present? && current_ability.can?(:read, seller.present? ? :seller_earnings : Spree::SellerPayout)
      end

      def self.required_scope
        :orders
      end

      def additional_read_permission
        'read_payouts' if preferred_includes_commission_invoices
      end

      def additional_seller_read_permission
        'read_seller_earnings' if preferred_includes_commission_invoices
      end

      def scope_includes
        [:issuer, :order, :original_invoice, :seller_payout, :external_references]
      end

      def csv_headers
        Spree::CSV::InvoicePresenter::HEADERS - omitted_headers
      end

      def to_csv_options
        { omit_headers: omitted_headers }
      end

      # Columns a seller's own export leaves out.
      #
      # @return [Array<String>]
      def omitted_headers
        seller.present? ? SELLER_OMITTED_HEADERS : []
      end

      # Commission invoices belong to seller payouts, so only a creator known
      # to read payouts gets them. An export made with an API key records no
      # user, and so cannot show it may.
      def scope
        preferred_includes_commission_invoices ? super : super.where(seller_payout_id: nil)
      end
    end
  end
end
