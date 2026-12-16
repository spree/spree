module Spree
  module Api
    module V3
      module Seller
        module OptionTypes
          # Adds a value to one of the marketplace's option types, when the
          # store's `seller_option_additions` lets sellers add values. Gated on
          # `write_products`, since a value exists to build variants from.
          class OptionValuesController < Seller::ResourceController
            include Spree::Api::V3::OptionAdditionsResource

            scoped_resource :products

            request_params :option_value do |body|
              body.attribute :label, :string, required: true, on: :create, example: 'Navy blue'
              body.attribute :name, :string,
                             example: 'navy-blue',
                             description: 'Made from the label when left out. Needed when the label has no Latin letters.'
              body.attribute :color_code, :string,
                             example: '#000080',
                             description: "Hex color. Only meaningful when the option type's `kind` is `color_swatch`."
            end

            protected

            def model_class
              Spree::OptionValue
            end

            def serializer_class
              Spree.api.option_value_serializer
            end

            def set_parent
              @parent = Spree::OptionType.for_store(current_store).find_by_prefix_id!(params[:option_type_id])
            end

            def option_additions_seller
              current_seller
            end

            # The service refuses it when the store's setting does not allow it.
            def add_option
              option_additions.add_option_value(@parent, **addition_params.slice(:label, :name, :color_code))
            end
          end
        end
      end
    end
  end
end
