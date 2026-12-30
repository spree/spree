module Spree
  module Api
    module V3
      # Store API Cart Serializer
      # Pre-purchase cart data with checkout progression info
      class CartSerializer < BaseSerializer
        typelize number: [:string, deprecated: 'Use `id`; a cart has no order number. Removed in 6.5.'],
                 current_step: :string, completed_steps: 'string[]', token: :string,
                 email: [:string, nullable: true], customer_note: [:string, nullable: true],
                 market_id: [:string, nullable: true], channel_id: [:string, nullable: true], currency: [:string, enum: Spree::Money::Rounding::CURRENCY_CODES, enum_type_name: 'CurrencyCode'],
                 locale: [:string, nullable: true, enum: Spree::Locales::ALL, enum_type_name: 'LocaleCode'], total_quantity: :number, coupon_code: [:string, nullable: true],
                 preferred_stock_location_id: [:string, nullable: true], company_id: [:string, nullable: true],
                 company_name: [:string, nullable: true], po_number: [:string, nullable: true],
                 po_number_required: :boolean, po_document_filename: [:string, nullable: true],
                 po_document_byte_size: ['number | null'], order_minimum: [:string, nullable: true],
                 order_minimum_shortfall: [:string, nullable: true], below_order_minimum: ['boolean | null'],
                 freight_summary: [:FreightSummary, nullable: true],
                 shipping_eq_billing_address: :boolean,
                 agent_name: [:string, nullable: true, comment: 'The shopping agent that started this cart. Null when none did'],
                 sign_in_required: [:boolean, comment: 'Whether the shopper must sign in before this cart can be completed'],
                 payment_in_progress: [:boolean,
                                       comment: 'Whether a payment provider has accepted a payment for this cart and the order is not placed yet. ' \
                                                'The cart cannot be changed or paid again meanwhile'],
                 billing_address: { nullable: true }, shipping_address: { nullable: true },
                 gift_card: { nullable: true }, market: { nullable: true }

        prefixed_id_attributes :market

        # Which surface this cart belongs to — lets a multi-channel storefront
        # verify a cookie-persisted cart against its own channel before
        # adopting it (see the wholesale reference storefront's cart guard).
        prefixed_id_attributes :channel

        # Pickup selection — mirrors the writable param on cart update.
        prefixed_id_attributes :preferred_stock_location

        # Which company node the purchase is for — mirrors the writable
        # `company_id` param. Read from the column, never re-resolved.
        prefixed_id_attributes :company

        attribute :company_name do |cart|
          cart.company&.name
        end

        # The buyer's own purchase-order reference, and whether their company
        # demands one — the storefront marks the field required from this
        # rather than fetching the company to ask.
        attribute :po_number_required, &:po_number_required?

        attribute :po_document_filename do |cart|
          cart.po_document.blob&.filename&.to_s if cart.po_document.attached?
        end

        attribute :po_document_byte_size do |cart|
          cart.po_document.blob&.byte_size if cart.po_document.attached?
        end

        pricing_access_attribute

        # @deprecated `number` mirrors `id` (carts have no order-style
        #   number) — kept until 6.5 for 5.x clients.
        attributes :number, :token, :email, :customer_note, :po_number,
                   :currency, :locale, :total_quantity

        typelize({ code: [:string, comment: 'Machine-readable warning code, e.g. line_item_removed'],
                   message: [:string, comment: 'Human-readable warning message'],
                   line_item_id?: [:string, comment: 'Line item the warning is about, when there is one'],
                   variant_id?: [:string, comment: 'Variant the warning is about, when there is one'],
                   item_index?: [:number, comment: 'Position in the submitted items, for a warning raised while applying a batch of item changes'],
                   discount_code?: [:string, comment: 'The discount code the warning is about, for a full list of codes sent on update'] },
                 multi: true, comment: 'Problems found with the cart, such as an item removed after a stock change')
        attribute(:warnings, &:warnings)

        attributes :coupon_code, :agent_name

        attribute :sign_in_required, &:guest_checkout_disallowed?
        attribute :payment_in_progress, &:payment_in_progress?

        # Nulled for gated (prices_hidden) guests so the cart can't leak the
        # prices that product/variant serializers already withhold.
        include Spree::Api::V3::PurchaseSummary
        money_attributes :adjustment_total, :display_adjustment_total,
                         descriptions: { adjustment_total: 'Every discount, fee and added tax together, as one amount.' }

        attribute :current_step do |order|
          order.current_checkout_step
        end

        attribute :completed_steps do |order|
          order.completed_checkout_steps
        end

        # The order-minimum requirement names both amounts in its message, so
        # it is dropped rather than redacted for a gated guest: a requirement
        # with its numbers stripped tells them nothing they can act on.
        typelize({ step: [:string, comment: 'Checkout step this requirement belongs to, e.g. payment'],
                   field: [:string, comment: 'Field that needs to be satisfied'],
                   code: [:string, comment: 'Machine-readable requirement code, e.g. order_minimum_not_met'],
                   message: [:string, comment: 'Human-readable requirement message'],
                   line_item_id: [:string, optional: true, comment: 'The line this requirement is about, when it is about one line'] },
                 multi: true, comment: 'What is still missing before the cart can be completed')
        attribute :requirements do |order|
          # 5.6 storefronts matched the delivery requirement by its field, so
          # it keeps the old name until 6.5; `code` already carries the new one.
          requirements = Spree::Checkout::Requirements.new(order).call.map do |requirement|
            requirement[:field] == 'delivery_method' ? requirement.merge(field: 'shipping_method') : requirement
          end
          next requirements unless params[:hide_prices]

          requirements.reject { |requirement| requirement[:code] == 'order_minimum_not_met' }
        end

        # The order minimum in force for this buyer, or nil when their
        # agreements state none. Exposed alongside the shortfall so a
        # storefront can render "$180 to reach the $500 minimum" without
        # doing the arithmetic or knowing where the number came from.
        #
        # Gated with the rest of the price surface: a threshold and a
        # shortfall are amounts, and a storefront that hides prices from
        # guests must not hand them "$180 short of $500" instead.
        attribute :order_minimum do |order|
          Spree::Money::Rounding.format(order.order_minimum_amount, order.currency) unless params[:hide_prices]
        end

        attribute :order_minimum_shortfall do |order|
          Spree::Money::Rounding.format(order.order_minimum_shortfall, order.currency) unless params[:hide_prices]
        end

        attribute :below_order_minimum do |order|
          order.below_order_minimum? unless params[:hide_prices]
        end

        # The shipment as a freight forwarder reads it: cartons, pallets,
        # cubic meters, gross weight. Null for anything the store never
        # measured that way, which is every retail cart.
        #
        # The totals are logistics rather than amounts, so they survive a
        # storefront that hides prices; the per-line SKU and product name do
        # not, being the catalog identity such a storefront exists to
        # withhold.
        one :freight_summary, resource: proc { Spree.api.freight_summary_serializer }

        attribute :shipping_eq_billing_address, &:shipping_eq_billing_address?

        many :order_promotions, key: :discounts, resource: proc { Spree.api.applied_promotion_serializer }
        # Itemized charges (duties, surcharges, COD, handling). Storefronts
        # group and label these themselves — cross-border duty in particular
        # has to be shown broken out rather than folded into a total.
        many :fees, resource: proc { Spree.api.fee_serializer }
        many :line_items, key: :items, resource: proc { Spree.api.line_item_serializer }
        many :fulfillments, resource: proc { Spree.api.fulfillment_serializer }
        one :billing_address, resource: proc { Spree.api.address_serializer }
        one :shipping_address, resource: proc { Spree.api.address_serializer }

        many :payment_methods, resource: proc { Spree.api.payment_method_serializer }
        one :gift_card, resource: proc { Spree.api.gift_card_serializer }
        one :market, resource: proc { Spree.api.market_serializer }

        expandable_custom_fields
      end
    end
  end
end
