module Spree
  module Api
    module V3
      # Store API Variant Serializer
      # Customer-facing variant data with limited fields
      class VariantSerializer < BaseSerializer
        typelize product_id: :string, sku: [:string, nullable: true], barcode: [:string, nullable: true],
                 options_text: :string, track_inventory: :boolean, media_count: :number,
                 thumbnail_url: [:string, nullable: true],
                 purchasable: :boolean, in_stock: :boolean, backorderable: :boolean, preorder: :boolean,
                 preorder_ships_at: [:string, nullable: true],
                 weight: [:number, nullable: true], height: [:number, nullable: true], width: [:number, nullable: true], depth: [:number, nullable: true],
                 weight_unit: [:string, enum: Spree::Variant::WEIGHT_UNITS, enum_type_name: 'WeightUnit'], dimensions_unit: [:string, enum: Spree::Variant::DIMENSION_UNITS, enum_type_name: 'DimensionUnit'],
                 price: 'Price',
                 original_price: ['Price', nullable: true],
                 minimum_order_quantity: :number, order_multiple: :number,
                 purchase_unit: [:string, enum: Spree::Variant::PURCHASE_UNITS, enum_type_name: 'PurchaseUnit'], units_per_carton: ['number | null'],
                 seller_id: [:string, nullable: true],
                 gift_card: [:boolean, comment: "True when the variant is a gift card denomination; its price is the card's face value."]

        prefixed_id_attributes :product

        pricing_access_attribute

        attribute :gift_card, &:gift_card?

        attributes :sku, :barcode, :options_text, :track_inventory, :media_count

        # Customer-facing "ships by" promise — only while the variant is a
        # pre-order (nil otherwise, even if a stale date lingers on the column).
        attribute :preorder_ships_at do |variant|
          variant.preorder_ships_at&.iso8601 if variant.preorder?
        end

        # Main variant image URL for listings (cached primary_media)
        attribute :thumbnail_url do |variant|
          image_url_for(variant.primary_media)
        end

        attribute :purchasable do |variant|
          variant.purchasable_in?(current_currency, quote: price_for(variant))
        end

        attribute :in_stock, &:in_stock?

        attribute :backorderable, &:backorderable?

        attribute :preorder, &:preorder?

        attribute :weight do |variant|
          variant.weight&.to_f
        end

        attribute :height do |variant|
          variant.height&.to_f
        end

        attribute :width do |variant|
          variant.width&.to_f
        end

        attribute :depth do |variant|
          variant.depth&.to_f
        end

        # Resolved, not the raw columns: a variant that states no unit of its
        # own is measured in the store's, so the numbers above are meaningless
        # without this. Always present for the same reason the quantity rules
        # below are — a caller should not have to fetch the store to read a
        # weight.
        attribute :weight_unit, &:weight_unit

        attribute :dimensions_unit, &:dimensions_unit

        # The buyer's RESOLVED rules — their catalog terms over the variant's
        # base — so a storefront draws the right stepper without knowing
        # which of the two answered. Always present: an unrestricted variant
        # reads 1 and 1, which is a valid stepper rather than a special case.
        attribute :minimum_order_quantity do |variant|
          quantity_rule_for(variant).minimum
        end

        attribute :order_multiple do |variant|
          quantity_rule_for(variant).multiple
        end

        # What the buyer is quoted in. Stored quantities stay units at every
        # level; this only says how to present them.
        attribute :purchase_unit do |variant|
          variant.purchase_unit.presence || 'unit'
        end

        attributes :units_per_carton

        # Price object - calculated price with price list resolution
        attribute :price do |variant|
          price = price_for(variant)
          price_serializer.new(price, params: params).to_h if price.present?
        end

        # Original price - base price without price list resolution (for showing strikethrough)
        # Returns null when same as calculated price, only populated when a price list discount is applied
        attribute :original_price do |variant|
          calculated = price_for(variant)
          base = price_in(variant)

          if calculated.present? && base.present? && calculated.id != base.id
            price_serializer.new(base, params: params).to_h
          end
        end

        # Who sells this variant — one answer, resolved on the model, so a
        # storefront never learns whether it came from the product (an owned
        # listing) or the row itself (a master shared by several sellers). Nil
        # is first-party. Shoppers comparing offers on one page group by this,
        # so it is a plain attribute rather than an expand.
        prefixed_id_attributes seller_id: :resolved_seller

        one :seller,
            resource: proc { Spree.api.seller_serializer },
            if: proc { expand?('seller') } do |variant|
          variant.resolved_seller
        end

        # Conditional associations
        one :primary_media,
            resource: proc { Spree.api.media_serializer },
            if: proc { expand?('primary_media') }

        many :gallery_media,
             key: :media,
             resource: proc { Spree.api.media_serializer },
             if: proc { expand?('media') }

        many :option_values, resource: proc { Spree.api.option_value_serializer }

        expandable_custom_fields

        typelize prior_price: ['PriceHistory', nullable: true]

        attribute :prior_price,
                  if: proc { expand?('prior_price') } do |variant|
          record = price_in(variant)&.prior_price
          price_history_serializer.new(record, params: params).to_h if record
        end

        typelize price_breaks: ['PriceBreak', multi: true, nullable: true,
                                              comment: 'What this buyer pays per unit for larger quantities, smallest quantity first. ' \
                                                       'Empty when there are none to show: the price does not change with quantity, or the ' \
                                                       'pricing provider does not say where it does. Null when the caller may not ' \
                                                       'see price breaks: only a signed-in customer who buys for an active company may, their ' \
                                                       'only one or the one the request names, and only while prices are not hidden.']

        attribute :price_breaks,
                  if: proc { expand?('price_breaks') } do |variant|
          price_breaks_for(variant)&.map { |price_break| Spree.api.price_break_serializer.new(price_break, params: params).to_h }
        end
      end
    end
  end
end
