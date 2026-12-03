module Spree
  module Emails
    class LineItemSerializer < Spree::Api::V3::LineItemSerializer
      # What the shopper wrote on the line (an engraving, a gift note), always
      # printed under it, and nothing admin-only.
      many :storefront_custom_fields, key: :custom_fields, resource: Spree::Emails::CustomFieldSerializer

      include Spree::Emails::PurchasedItemAttributes

      without_display_money

      many :option_values, resource: Spree::Emails::OptionValueSerializer

      typelize sku: [:string, nullable: true], amount: :string,
               url: [:string, nullable: true], image_url: [:string, nullable: true]

      attributes :sku

      # Price times quantity, before discounts — what the line cost.
      attribute :amount do |line_item|
        Spree::Money::Rounding.format(line_item.amount, line_item.currency)
      end

      # The full-size image; emails show the thumbnail in `image_url`.
      attributes :thumbnail_url, if: proc { false }
    end
  end
end
