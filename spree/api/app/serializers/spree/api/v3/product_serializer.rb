module Spree
  module Api
    module V3
      # Store API Product Serializer
      # Customer-facing product data with limited fields
      class ProductSerializer < BaseSerializer
        typelize name: :string, description: [:string, nullable: true], description_html: [:string, nullable: true], slug: :string,
                 meta_title: [:string, nullable: true],
                 meta_description: [:string, nullable: true], meta_keywords: [:string, nullable: true],
                 variant_count: :number,
                 default_variant_id: :string,
                 buy_box_variant_id: [:string, nullable: true],
                 thumbnail_url: [:string, nullable: true],
                 available_on: [:string, nullable: true],
                 preorder_ships_at: [:string, nullable: true],
                 purchasable: :boolean, in_stock: :boolean, backorderable: :boolean, available: :boolean,
                 preorder: :boolean, returnable: :boolean,
                 price: 'Price',
                 original_price: ['Price', nullable: true],
                 tags: [:string, multi: true],
                 storefront_url: [:string,
                                  { nullable: true,
                                    comment: "The product's page on the store's storefront. Null when the store has no storefront URL." }],
                 gift_card: [:boolean,
                             comment: 'True when the product is a gift card: each variant is a denomination, ' \
                                      'and buying one issues a card per unit when the order is paid.']

        pricing_access_attribute

        attributes :name, :slug, :gift_card,
                   :meta_title, :meta_description, :meta_keywords,
                   :variant_count,
                   available_on: :iso8601, preorder_ships_at: :iso8601

        # A variant priced only for this shopper (a price list, a pricing
        # provider) has no base price, so when none has one the shopper's own
        # quotes are asked, resolving them only for variants that have stock.
        attribute :purchasable do |product|
          product.any_variant_available?(current_currency) ||
            product.sellable_variants.any? do |variant|
              variant.purchasable? && variant.purchasable_in?(current_currency, quote: price_for(variant))
            end
        end

        # True when this product is currently offered as a pre-order on the
        # requesting channel.
        attribute :preorder, &:preorder?

        attribute :in_stock, &:in_stock?

        # False for goods sold as non-returnable (final sale, or exempt from
        # the EU right of withdrawal) — stated before purchase, as the law
        # requires. Variants may say otherwise; read the variant's own flag.
        attributes :returnable

        attribute :backorderable, &:backorderable?

        attribute :available, &:available?

        attribute :description do |product|
          next if product.description.blank?

          Spree::RichTextHelper.to_plain_text(product.description)
        end

        attribute :description_html do |product|
          product.description
        end

        # The product's stable identity for add-to-cart. Deliberately NOT the
        # buy-box winner: that moves with price and stock, and a client that
        # cached or linked this id must not find it pointing at a different
        # row tomorrow. On a single-seller catalog the two coincide anyway.
        prefixed_id_attributes :default_variant

        # The offer a storefront should lead with when several sellers share
        # the listing — the buy-box winner in the request's currency. Nil when
        # nothing wins. Separate from `default_variant_id` so a storefront opts
        # into the marketplace behaviour without the identity field moving
        # under it; storefronts that ignore it lose nothing.
        attribute :buy_box_variant_id do |product|
          product.buy_box_variant(currency: current_currency)&.prefixed_id
        end

        # Main product image URL for listings (cached primary_media)
        attribute :thumbnail_url do |product|
          image_url_for(product.primary_media)
        end

        attribute :tags do |product|
          product.tags.map(&:name) # not pluck as we preload tags
        end

        attribute :storefront_url do |product|
          product.storefront_url(storefront_origin)
        end

        # Price object - calculated price with price list resolution.
        #
        # Priced off the buy-box winner, not `default_variant_id`. Price is a
        # display fact that already moves with price lists and currency, so it
        # is not an identity — and it must agree with `buy_box_variant_id`: the
        # price a shopper sees is the price of the offer they are shown. On a
        # single-seller catalog winner and default variant are the same row.
        attribute :price do |product|
          price = price_for(featured_variant(product))
          price_serializer.new(price, params: params).to_h if price.present?
        end

        # Original price - base price without price list resolution (for showing strikethrough)
        # Returns null when same as calculated price, only populated when a price list discount is applied
        attribute :original_price do |product|
          variant = featured_variant(product)
          calculated = price_for(variant)
          base = price_in(variant)

          if calculated.present? && base.present? && calculated.id != base.id
            price_serializer.new(base, params: params).to_h
          end
        end

        # Nil on the marketplace's own first-party products. The id is always
        # present so a storefront can group or link by seller without paying
        # for the expand; `?expand=seller` adds the public profile.
        prefixed_id_attributes :seller

        # Conditional associations
        one :seller,
            resource: proc { Spree.api.seller_serializer },
            if: proc { expand?('seller') }

        one :primary_media,
            resource: proc { Spree.api.media_serializer },
            if: proc { expand?('primary_media') }

        many :gallery_media,
             key: :media,
             resource: proc { Spree.api.media_serializer },
             if: proc { expand?('media') }

        many :variants,
             resource: proc { Spree.api.variant_serializer },
             if: proc { expand?('variants') }

        one :default_variant,
            resource: proc { Spree.api.variant_serializer },
            if: proc { expand?('default_variant') }

        many :option_types,
             resource: proc { Spree.api.option_type_serializer },
             if: proc { expand?('option_types') }

        many :option_values,
             resource: proc { Spree.api.option_value_serializer },
             if: proc { expand?('option_values') }

        # Only the categories this channel shows (Spree::Category.published_on).
        many :categories,
             proc { |categories, params|
               store_id = params[:store].id
               categories.select { |c| c.store_id == store_id && Spree::Current.storefront_category_ids.include?(c.id) }
             },
             resource: proc { Spree.api.category_serializer },
             if: proc { expand?('categories') }

        expandable_custom_fields

        # What customers fill in when buying this product (an engraving, a
        # gift note), in the order its type lists them. `required` in each
        # field's rules says whether this product requires it.
        typelize line_item_fields: [:CustomFieldDefinition, multi: true, comment: 'What a customer fills in per line, sent as `custom_fields` on add']
        many :line_item_fields,
             source: proc { line_item_custom_field_definitions },
             resource: proc { Spree.api.custom_field_definition_serializer },
             if: proc { expand?('line_item_fields') }

        typelize prior_price: ['PriceHistory', nullable: true],
                 seller_id: [:string, nullable: true]

        attribute :prior_price,
                  if: proc { expand?('prior_price') } do |product|
          record = price_in(featured_variant(product))&.prior_price
          price_history_serializer.new(record, params: params).to_h if record
        end

        private

        # Read once per request for the request's own store: every product in a
        # response, nested ones included, shares it.
        def storefront_origin
          return Spree::Current.storefront_origin if current_store.nil? || current_store == Spree::Current.store

          current_store.preferred_storefront_url.presence
        end
      end
    end
  end
end
