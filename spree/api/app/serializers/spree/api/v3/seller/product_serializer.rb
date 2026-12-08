module Spree
  module Api
    module V3
      module Seller
        # A seller's own product.
        #
        # Read and write have to name the same fields: the panel loads a
        # product into a form and sends it back, so anything the controller
        # accepts but this withholds would be blanked on save. The reverse
        # matters too — how a product is filed (categories, collections, tags)
        # is the marketplace's own merchandising, so it is neither written nor
        # read here. The type and the delivery profile are: a seller picks
        # both from the marketplace's list
        # (docs/plans/6.0-multi-vendor-marketplace.md, Decision 13).
        class ProductSerializer < V3::ProductSerializer
          # Back-office lists draw these at 40–48px: the 256px variant, not the
          # full-size upload the storefront's product cards use (#15385).
          attribute :thumbnail_url do |product|
            image_url_for(product.primary_media, variant: :small)
          end

          without_formatted_money(:seller)

          # A storefront reads these to collect line item input; the back office edits them on the product type.
          _attributes.delete(:line_item_fields)

          typelize status: [:string, enum: Spree::Product.statuses, enum_type_name: 'ProductStatus'], metadata: 'Record<string, unknown>',
                   product_type_id: [:string, nullable: true],
                   delivery_profile_id: [:string, nullable: true],
                   total_on_hand: [:number, nullable: true],
                   market_availability: [:string, enum: Spree::Product::MARKET_AVAILABILITY_MODES, enum_type_name: 'ProductMarketAvailability'],
                   market_ids: [:string, multi: true],
                   submission: ['ProductSubmission', nullable: true]

          attributes :status, :metadata, created_at: :iso8601, updated_at: :iso8601

          prefixed_id_attributes :product_type, :delivery_profile

          # Null when any variant is not tracked: its stock is unlimited, which
          # is not a number to send.
          attribute :total_on_hand do |product|
            total = product.total_on_hand
            total.to_i unless total.infinite?
          end

          attribute :market_availability, &:market_availability_mode
          attribute :market_ids, &:market_availability_prefixed_market_ids

          many :variants,
               resource: proc { Spree.api.seller_variant_serializer },
               if: proc { expand?('variants') }

          one :default_variant,
              resource: proc { Spree.api.seller_variant_serializer },
              if: proc { expand?('default_variant') }

          many :gallery_media,
               key: :media,
               resource: proc { Spree.api.seller_media_serializer },
               if: proc { expand?('media') }

          many :option_types,
               resource: proc { Spree.api.seller_option_type_serializer },
               if: proc { expand?('option_types') }

          # Why the marketplace sent this back, so the panel can show it
          # against a rejected listing without a second request. Expanded
          # rather than always sent — it is a per-product query, and the
          # products list has no use for it.
          one :latest_submission,
              key: :submission,
              resource: proc { Spree.api.product_submission_serializer },
              if: proc { expand?('submission') }
        end
      end
    end
  end
end
