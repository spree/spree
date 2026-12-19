module Spree
  module Exports
    class Orders < Spree::Export
      # The columns a seller's own export carries: what
      # `Spree::Api::V3::Seller::OrderSerializer` shows them, nothing more. An
      # allow-list, so a column added to the presenter later stays out of a
      # seller's file until someone decides it belongs there.
      #
      # Left out: the buyer's email, the one contact detail that lets a
      # marketplace's customer be taken off the marketplace
      # (docs/plans/6.1-marketplace-message-relay.md); the discount code,
      # store credit and payment type, which are how the buyer paid the
      # marketplace; and who cancelled, which names the operator's staff.
      #
      # The addresses stay, phones included: a seller is merchant of record
      # for their own child order, so they ship to one and invoice against the
      # other, and the phone on the shipping address is how they reach a buyer
      # about a delivery.
      SELLER_HEADERS = [
        'Number', 'Status', 'Currency', 'Subtotal', 'Shipping', 'Taxes', 'Taxes included', 'Discount Used',
        'Free Shipping', 'Discount', 'Total', 'Shipping method', 'Total weight', 'Product ID', 'Item Quantity',
        'Item SKU', 'Item Name', 'Item Price', 'Item Total Discount', 'Item Total Price', 'Item requires shipping',
        'Item taxbale', 'Item Seller', 'Category lvl0', 'Category lvl1', 'Category lvl2', 'Category lvl3',
        'Category lvl4', 'Billing Name', 'Billing Address 1', 'Billing Address 2', 'Billing Company', 'Billing City',
        'Billing Zip', 'Billing State', 'Billing Country', 'Billing Phone', 'Shipping Name', 'Shipping Address 1',
        'Shipping Address 2', 'Shipping Company', 'Shipping City', 'Shipping Zip', 'Shipping State',
        'Shipping Country', 'Shipping Phone', 'Placed at', 'Shipped at', 'Cancelled at', 'Notes'
      ].freeze

      SELLER_OMITTED_HEADERS = (Spree::CSV::OrderLineItemPresenter::HEADERS - SELLER_HEADERS).freeze

      def scope_includes
        [
          :store,
          :payments,
          :shipments,
          :bill_address,
          :ship_address,
          { line_items: { variant: { product: [:categories] } } },
          { custom_fields: :custom_field_definition }
        ]
      end

      def deduplicate_records?
        true
      end

      def multi_line_csv?
        true
      end

      def csv_headers
        Spree::CSV::OrderLineItemPresenter.headers(omit_headers: omitted_headers) + custom_fields_headers
      end

      def to_csv_options
        { omit_headers: omitted_headers, custom_field_definitions: custom_field_definitions }
      end

      # Columns a seller's own export leaves out.
      #
      # @return [Array<String>]
      def omitted_headers
        seller.present? ? SELLER_OMITTED_HEADERS : []
      end

      # What the shopper filled in at checkout, as on the seller's order page.
      def seller_custom_field_definitions(definitions)
        definitions.storefront_writable.storefront_visible
      end
    end
  end
end
