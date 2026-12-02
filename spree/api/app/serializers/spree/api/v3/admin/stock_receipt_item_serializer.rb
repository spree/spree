module Spree
  module Api
    module V3
      module Admin
        # One line of a delivery: how many of a document's line arrived, how
        # many were refused, and why.
        class StockReceiptItemSerializer < V3::BaseSerializer
          thumbnail_size :small

          typelize quantity_accepted: :number,
                   quantity_rejected: :number,
                   rejection_reason: [:string, enum: Spree::StockReceiptItem::REJECTION_REASONS, nullable: true, enum_type_name: 'StockReceiptRejectionReason'],
                   notes: 'string | null',
                   line_type: [:string, enum: %w[purchase_order_item stock_transfer_item], enum_type_name: 'StockReceiptLineType'],
                   line_id: 'string | null',
                   product_id: 'string | null',
                   variant_id: 'string | null',
                   variant_name: 'string | null',
                   variant_sku: 'string | null',
                   thumbnail_url: 'string | null'

          attributes :quantity_accepted, :quantity_rejected, :rejection_reason, :notes

          # The document line this delivery counted against, as the client
          # names it: `purchase_order_item` or `stock_transfer_item`.
          attribute :line_type do |item|
            item.line_type.demodulize.underscore
          end

          prefixed_id_attributes :line, :variant

          # The product the line's variant belongs to, so a delivery's line
          # can link to the screen where that SKU's stock lives.
          attribute :product_id do |item|
            item.variant&.product&.prefixed_id
          end

          attribute :variant_name do |item|
            item.variant&.product&.name
          end

          attribute :variant_sku do |item|
            item.variant&.sku
          end

          attribute :thumbnail_url do |item|
            image_url_for(item.line&.thumbnail, variant: thumbnail_variant)
          end
        end
      end
    end
  end
end
