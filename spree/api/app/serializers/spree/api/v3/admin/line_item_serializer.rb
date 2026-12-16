module Spree
  module Api
    module V3
      module Admin
        # Admin API Line Item Serializer
        # Extends the store serializer with metadata visibility
        class LineItemSerializer < V3::LineItemSerializer
          # Back-office lists draw these at 40–48px: the 256px variant, not the
          # full-size upload the storefront's product cards use (#15385).
          attribute :thumbnail_url do |line_item|
            image_url_for(line_item.thumbnail, variant: :small)
          end

          include Concerns::ExternalReferencesAttribute

          without_formatted_money

          # The Admin API has no guest gating — money fields inherited from the
          # store serializer are always present, so override their nullability.
          typelize price: [:string, { nullable: false }],
                   total: [:string, { nullable: false }],
                   adjustment_total: [:string, { nullable: false }],
                   additional_tax_total: [:string, { nullable: false }],
                   included_tax_total: [:string, { nullable: false }],
                   discount_total: [:string, { nullable: false }],
                   pre_tax_amount: [:string, { nullable: false }],
                   discounted_amount: [:string, { nullable: false }]

          typelize metadata: 'Record<string, unknown>',
                   cost_price: [:string, nullable: true],
                   tax_category_id: [:string, nullable: true],
                   price_source: [:string, nullable: true],
                   catalog_price: [:string, nullable: true],
                   price_list_id: [:string, nullable: true],
                   price_list_name: [:string, nullable: true],
                   catalog_id: [:string, nullable: true],
                   catalog_name: [:string, nullable: true],
                   product_id: [:string, nullable: true],
                   sku: [:string, nullable: true]

          # price_source is operational provenance — admin-only, never on the
          # store serializer.
          attributes :metadata, :price_source, :sku,
                     created_at: :iso8601, updated_at: :iso8601

          # Base price, not resolved: resolving would call the pricing provider
          # once per line on a read path that must stay provider-free.
          attribute :catalog_price do |line_item|
            Spree::Money::Rounding.format(line_item.variant&.amount_in(line_item.currency), line_item.currency,
                                          unit_price: true)
          end

          # Which agreement priced this line. The list id is stamped on the
          # row and never re-resolved (the same reason `catalog_price` above
          # is a base price); the catalog is whichever one owns that list
          # now, so moving a list between catalogs re-labels past orders.
          # Empty on a shop-price or hand-negotiated line. Names ride along
          # beside the ids so a page of lines does not cost a request each to
          # label, as `company_name` already does.
          prefixed_id_attributes :price_list

          attribute :price_list_name do |line_item|
            line_item.price_list&.name
          end

          attribute :catalog_id do |line_item|
            line_item.price_list&.catalog&.prefixed_id
          end

          attribute :catalog_name do |line_item|
            line_item.price_list&.catalog&.name
          end

          money_attributes :cost_price, unit_price: true

          prefixed_id_attributes :tax_category

          # So an order page can link each line to its product without
          # expanding the variant.
          prefixed_id_attributes :product

          # Override inherited associations to use admin serializers
          many :option_values, resource: proc { Spree.api.admin_option_value_serializer }
          many :digital_links, resource: proc { Spree.api.admin_digital_link_serializer }
          many :tax_lines, resource: proc { Spree.api.admin_tax_line_serializer }, if: proc { expand?('tax_lines') }

          # `seller_id` comes from the store serializer; the expand resolves
          # to the operator's view of the seller rather than the public one.
          one :seller,
              resource: proc { Spree.api.admin_seller_serializer },
              if: proc { expand?('seller') }

          one :variant,
              resource: proc { Spree.api.admin_variant_serializer },
              if: proc { expand?('variant') }

          one :tax_category,
              resource: proc { Spree.api.admin_tax_category_serializer },
              if: proc { expand?('tax_category') }

          one :gift_card_recipient, key: :recipient, resource: proc { Spree.api.admin_gift_card_recipient_serializer },
                                    source: proc { gift_card_recipient if gift_card? }
          many :gift_cards, resource: proc { Spree.api.admin_gift_card_serializer },
                            source: proc { gift_card? ? gift_cards : [] },
                            if: proc { |line_item| line_item.order_id.present? }

          expandable_custom_fields admin: true
        end
      end
    end
  end
end
