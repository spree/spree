module Spree
  module Api
    module V3
      module Admin
        # An open cart as the back office lists it: who started it, when, what
        # it holds, and whether it is active or abandoned. Admin::CartSerializer
        # is the full checkout state, which an order's `expand=cart` returns.
        class CartSummarySerializer < BaseSerializer
          include Spree::Api::V3::Admin::AgentAttributes

          STATUS_COMMENT = "`abandoned` once the cart has not changed for the store's abandoned-cart window, as the reports count it".freeze

          typelize email: [:string, nullable: true, comment: "The email given at checkout, or the signed-in customer's"],
                   name: [:string, nullable: true, comment: "The billing or shipping name, or the signed-in customer's"],
                   customer_id: [:string, nullable: true],
                   currency: [:string, enum: Spree::Money::Rounding::CURRENCY_CODES, enum_type_name: 'CurrencyCode'],
                   total_quantity: [:number, comment: 'How many units the cart holds'],
                   status: [:string, { enum: Spree::Cart::OPEN_STATUSES, enum_type_name: 'CartStatus',
                                       comment: STATUS_COMMENT }]

          typelize locale: [:string, nullable: true, enum: Spree::Locales::ALL, enum_type_name: 'LocaleCode'],
                   po_number: [:string, nullable: true]

          attributes :currency, :locale, :po_number, :total_quantity, created_at: :iso8601, updated_at: :iso8601

          # Requested by the list's sales channel and market columns, when shown.
          one :channel, resource: proc { Spree.api.admin_channel_serializer }, if: proc { expand?('channel') }
          one :market, resource: proc { Spree.api.admin_market_serializer }, if: proc { expand?('market') }

          attribute :email, &:contact_email
          attribute :name, &:contact_name

          attribute :status, &:cart_status

          prefixed_id_attributes :customer

          money_attributes :total

          # Staff always see prices; only the storefront hides them.
          typelize total: [:string, nullable: false]
        end
      end
    end
  end
end
