module Spree
  module Api
    module V3
      class PriceListProductSerializer < BaseSerializer
        # A pair, not a record — it has no id of its own.
        _attributes.delete(:id)

        typelize price_list_id: :string, product_id: :string

        attribute :price_list_id do |price_list|
          Spree::PriceList.prefixed_id_for(price_list.id)
        end

        attribute :product_id do
          Spree::Product.prefixed_id_for(params[:product_id])
        end
      end
    end
  end
end
