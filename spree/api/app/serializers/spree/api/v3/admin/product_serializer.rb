module Spree
  module Api
    module V3
      module Admin
        # Admin API Product Serializer
        # Full product data including admin-only fields
        # Extends the store serializer with additional attributes
        class ProductSerializer < V3::ProductSerializer
          # Back-office lists draw these at 40–48px: the 256px variant, not the
          # full-size upload the storefront's product cards use (#15385).
          attribute :thumbnail_url do |product|
            image_url_for(product.primary_media, variant: :small)
          end

          without_formatted_money

          include Concerns::ExternalReferencesAttribute

          include Spree::Api::V3::Admin::Translatable

          typelize status: [:string, enum: Spree::Product.statuses, enum_type_name: 'ProductStatus'],
                   tax_category_id: [:string, nullable: true],
                   product_type_id: [:string, nullable: true],
                   delivery_profile_id: [:string, nullable: true],
                   seller_name: [:string, nullable: true],
                   total_on_hand: [:number, nullable: true],
                   market_availability: [:string, enum: Spree::Product::MARKET_AVAILABILITY_MODES, enum_type_name: 'ProductMarketAvailability'],
                   market_ids: [:string, multi: true],
                   price: ['Price', nullable: true],
                   deleted_at: [:string, nullable: true],
                   metadata: 'Record<string, unknown>',
                   submission: ['ProductSubmission', nullable: true],
                   collection_ids: [:string, multi: true, comment: 'Collections the product is hand-picked into; rule memberships are left out.'],
                   sold: [:boolean, optional: true, comment: 'Whether any order has bought the product. Sent only with `expand=sold`.']

          attributes :status,
                     :metadata, deleted_at: :iso8601,
                     created_at: :iso8601, updated_at: :iso8601

          prefixed_id_attributes :delivery_profile

          # A query per product, so only on request: the product page uses it
          # to lock the gift card switch once the product has sold.
          attribute :sold, if: proc { expand?('sold') }, &:sold?

          attribute :market_availability, &:market_availability_mode
          attribute :market_ids, &:market_availability_prefixed_market_ids

          # The live row in the review trail: who submitted, who decided,
          # when, and what the seller was told. Expanded rather than always
          # sent — it is a per-product query that the index has no use for.
          one :latest_submission,
              key: :submission,
              resource: proc { Spree.api.admin_product_submission_serializer },
              if: proc { expand?('submission') }

          # `seller_id` comes from the store serializer. The name rides along
          # so the products list can show who sells a row without expanding —
          # the full profile is `?expand=seller`.
          attribute :seller_name do |product|
            product.seller&.name
          end

          one :seller,
              resource: proc { Spree.api.admin_seller_serializer },
              if: proc { expand?('seller') }

          one :brand,
              resource: proc { Spree.api.admin_brand_serializer },
              if: proc { expand?('brand') }

          prefixed_id_attributes :product_type, :tax_category

          # Null when any variant is not tracked: its stock is unlimited, which
          # is not a number to send.
          attribute :total_on_hand do |product|
            total = product.total_on_hand
            total.to_i unless total.infinite?
          end

          attribute :price do |product|
            price = price_for(product.default_variant)
            Spree.api.admin_price_serializer.new(price, params: params).to_h if price&.persisted?
          end

          attribute :original_price do |product|
            variant = product.default_variant
            calculated = price_for(variant)
            base = price_in(variant)

            if calculated.present? && base.present? && calculated.id != base.id
              Spree.api.admin_price_serializer.new(base, params: params).to_h
            end
          end

          # Admin uses admin variant serializer
          many :variants,
               resource: proc { Spree.api.admin_variant_serializer },
               if: proc { expand?('variants') }

          one :default_variant,
              resource: proc { Spree.api.admin_variant_serializer },
              if: proc { expand?('default_variant') }

          one :primary_media,
              resource: proc { Spree.api.admin_media_serializer },
              if: proc { expand?('primary_media') }

          many :gallery_media,
               key: :media,
               resource: proc { Spree.api.admin_media_serializer },
               if: proc { expand?('media') }

          # Read/write symmetry: the product accepts inline `digital_assets` on
          # create, so it exposes them (opt-in via ?expand=digital_assets).
          many :digital_assets,
               resource: proc { Spree.api.admin_digital_asset_serializer },
               if: proc { expand?('digital_assets') }

          many :option_types,
               resource: proc { Spree.api.admin_option_type_serializer },
               if: proc { expand?('option_types') }

          many :option_values,
               resource: proc { Spree.api.admin_option_value_serializer },
               if: proc { expand?('option_values') }

          many :categories,
               proc { |categories, params|
                 store_id = params[:store].id
                 categories.select { |c| c.store_id == store_id }
               },
               resource: proc { Spree.api.admin_category_serializer },
               if: proc { expand?('categories') }

          many :collections,
               resource: proc { Spree.api.admin_collection_serializer },
               if: proc { expand?('collections') }

          attribute :collection_ids do |product|
            product.hand_picked_collection_ids.map { |id| Spree::Collection.prefixed_id_for(id) }
          end

          expandable_custom_fields admin: true

          # A storefront reads these to collect line item input; the back office edits them on the product type.
          _attributes.delete(:line_item_fields)

          many :publications,
               resource: proc { Spree.api.admin_product_publication_serializer },
               if: proc { expand?('publications') }

          typelize product_publications: ['ProductPublication', multi: true, optional: true, deprecated: 'Use `publications`. Removed in 6.6.']
          many :product_publications,
               resource: proc { Spree.api.admin_product_publication_serializer },
               if: proc { expand?('product_publications') }

          many :channels,
               resource: proc { Spree.api.admin_channel_serializer },
               if: proc { expand?('channels') }

          one :product_type,
              resource: proc { Spree.api.admin_product_type_serializer },
              if: proc { expand?('product_type') }
        end
      end
    end
  end
end
