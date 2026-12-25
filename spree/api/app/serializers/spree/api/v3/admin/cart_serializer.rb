# frozen_string_literal: true

module Spree
  module Api
    module V3
      module Admin
        # Admin Cart serializer — the store shape plus operational timestamps
        # and who the cart is for, slimmed to what inspecting a cart needs:
        # an order's `expand=cart`, and one open cart from the carts list. The cart's
        # fulfillment/payment sub-graphs are pre-conversion duplicates of the
        # order's own and are dropped (they also ballooned the generated type
        # graph past the TypeScript instantiation limit). Kept associations
        # are redeclared with admin counterparts — admin serializers never
        # reference store serializers.
        class CartSerializer < V3::CartSerializer
          without_formatted_money
          include AgentAttributes

          %i[fulfillments payments payment_methods gift_card discounts fees number token sign_in_required
             payment_in_progress].each { |key| _attributes.delete(key) }

          typelize completed_at: [:string, nullable: true],
                   token: [:string, nullable: true, comment: "Null while the cart is open: it is the guest's credential for the cart"],
                   status: [:string, { nullable: true, enum: Spree::Cart::OPEN_STATUSES, enum_type_name: 'CartStatus',
                                       comment: "#{CartSummarySerializer::STATUS_COMMENT}. Null once the cart is completed" }],
                   customer_id: [:string, nullable: true],
                   contact_email: [:string, nullable: true, comment: "The email given at checkout, or the signed-in customer's"],
                   contact_name: [:string, nullable: true, comment: "The billing or shipping name, or the signed-in customer's"],
                   accept_marketing: [:boolean, comment: 'Whether the buyer ticked marketing emails at checkout; false also when never asked'],
                   metadata: 'Record<string, unknown>'

          attributes :metadata, completed_at: :iso8601, created_at: :iso8601, updated_at: :iso8601

          attribute(:token) { |cart| cart.token if cart.completed_at? }
          attribute :status, &:cart_status
          attribute :contact_email, &:contact_email
          attribute :contact_name, &:contact_name
          attribute(:accept_marketing) { |cart| cart.accept_marketing == true }

          prefixed_id_attributes :customer

          many :order_promotions, key: :applied_promotions, resource: proc { Spree.api.admin_applied_promotion_serializer }
          many :line_items, key: :items, resource: proc { Spree.api.admin_line_item_serializer }
          one :billing_address, resource: proc { Spree.api.admin_address_serializer }
          one :shipping_address, resource: proc { Spree.api.admin_address_serializer }
          one :market, resource: proc { Spree.api.admin_market_serializer }

          # The typed money rows, as an order's own endpoints list them: a cart
          # has no nested endpoints, so it carries them.
          many :tax_lines, resource: proc { Spree.api.admin_tax_line_serializer }
          many :discounts, resource: proc { Spree.api.admin_discount_serializer }
          many :fees, resource: proc { Spree.api.admin_fee_serializer }

          one :customer, resource: proc { Spree.api.admin_customer_serializer }, if: proc { expand?('customer') }
          one :channel, resource: proc { Spree.api.admin_channel_serializer }, if: proc { expand?('channel') }

          # An admin twin, so this package carries its own type rather
          # than importing the store one.
          one :freight_summary, resource: proc { Spree.api.admin_freight_summary_serializer }

          expandable_custom_fields admin: true
        end
      end
    end
  end
end
