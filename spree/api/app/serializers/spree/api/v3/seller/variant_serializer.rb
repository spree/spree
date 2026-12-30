module Spree
  module Api
    module V3
      module Seller
        # One variant of a seller's own product.
        #
        # Carries what a seller manages: the SKU and barcode, what it cost
        # them, its weight and dimensions, its customs classification and what
        # is on the shelf. No `tax_category_id` or `delivery_profile_id` —
        # those are marketplace configuration and the seller cannot write them,
        # so showing them would invite an edit that silently does nothing.
        class VariantSerializer < V3::VariantSerializer
          # Back-office lists draw these at 40–48px: the 256px variant, not the
          # full-size upload the storefront's product cards use (#15385).
          attribute :thumbnail_url do |variant|
            image_url_for(variant.primary_media, variant: :small)
          end

          without_formatted_money(:seller)

          typelize position: :number,
                   cost_price: [:string, nullable: true],
                   cost_currency: [:string, nullable: true, enum: Spree::Money::Rounding::CURRENCY_CODES, enum_type_name: 'CurrencyCode'],
                   available_stock: [:number, nullable: true],
                   total_on_hand: [:number, nullable: true],
                   preorderable: :boolean,
                   preorder_ships_at: [:string, nullable: true],
                   backorder_limit: [:number, nullable: true],
                   hs_code: [:string, nullable: true],
                   country_of_origin: [:string, nullable: true, enum: Spree::IsoData.country_codes, enum_type_name: 'CountryCode'],
                   customs_description: [:string, nullable: true],
                   minimum_order_quantity: ['number | null'], order_multiple: ['number | null'],
                   returnable: [:boolean, nullable: true],
                   purchase_unit: [:string, nullable: true, enum: Spree::Variant::PURCHASE_UNITS, enum_type_name: 'PurchaseUnit'],
                   metadata: 'Record<string, unknown>'

          attributes :metadata, :position, :cost_currency,
                     :backorder_limit,
                     :hs_code, :country_of_origin, :customs_description,
                     preorder_ships_at: :iso8601,
                     created_at: :iso8601, updated_at: :iso8601

          money_attributes :cost_price, currency: :cost_currency, unit_price: true

          # The variant's own stored rules, not a buyer's resolved ones — a
          # seller edits the row.
          attribute :minimum_order_quantity, &:minimum_order_quantity
          attribute :order_multiple, &:order_multiple
          attribute :purchase_unit, &:purchase_unit
          # Nil defers to the product.
          attribute :returnable, &:returnable

          attribute :preorderable, &:preorderable?

          attribute :available_stock do |variant|
            variant.available_stock.to_i if variant.should_track_inventory?
          end

          attribute :total_on_hand do |variant|
            variant.total_on_hand.to_i if variant.should_track_inventory?
          end

          one :primary_media,
              resource: proc { Spree.api.seller_media_serializer },
              if: proc { expand?('primary_media') }

          many :gallery_media,
               key: :media,
               resource: proc { Spree.api.seller_media_serializer },
               if: proc { expand?('media') }

          many :prices,
               resource: proc { Spree.api.seller_price_serializer },
               if: proc { expand?('prices') }

          many :stock_levels,
               resource: proc { Spree.api.seller_stock_level_serializer },
               if: proc { expand?('stock_levels') }
        end
      end
    end
  end
end
