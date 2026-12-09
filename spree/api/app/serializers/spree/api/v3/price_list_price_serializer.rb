module Spree
  module Api
    module V3
      # One rung of a list's pricing, as the bulk writer leaves it.
      class PriceListPriceSerializer < BaseSerializer
        _attributes.delete(:id)

        typelize price_list_id: :string,
                 catalog_id: [:string, nullable: true],
                 product_id: :string,
                 variant_id: :string,
                 currency: [:string, enum: Spree::Money::Rounding::CURRENCY_CODES, enum_type_name: 'CurrencyCode'],
                 min_quantity: [:number, nullable: true],
                 amount: [:string, nullable: true],
                 previous_amount: [:string, nullable: true]

        attribute :price_list_id do |price_list|
          Spree::PriceList.prefixed_id_for(price_list.id)
        end

        attribute :catalog_id do |price_list|
          next nil if price_list.catalog_id.nil?

          Spree::Catalog.prefixed_id_for(price_list.catalog_id)
        end

        attribute :product_id do
          Spree::Product.prefixed_id_for(params[:product_id])
        end

        attribute :variant_id do
          Spree::Variant.prefixed_id_for(params[:variant_id])
        end

        attribute :currency do
          params[:currency]
        end

        attribute :min_quantity do
          params[:min_quantity]
        end

        attribute :amount do
          params[:amount]&.to_s
        end

        attribute :previous_amount do
          params[:previous_amount]&.to_s
        end
      end
    end
  end
end
