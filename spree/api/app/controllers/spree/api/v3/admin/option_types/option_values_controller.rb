module Spree
  module Api
    module V3
      module Admin
        module OptionTypes
          # Adds one value to an option type. The option type update replaces
          # the whole list, so code that only adds a value uses this instead:
          # a list loaded minutes ago would drop what sellers added since.
          class OptionValuesController < ResourceController
            include Spree::Api::V3::OptionAdditionsResource

            scoped_resource :products

            request_params :option_value do |body|
              body.attribute :label, :string, required: true, on: :create, example: 'Navy blue'
              body.attribute :name, :string, example: 'navy-blue', description: 'Made from the label when left out.'
              body.attribute :color_code, :string,
                             example: '#000080',
                             description: "Hex color. Only meaningful when the option type's `kind` is `color_swatch`."
            end

            protected

            def model_class
              Spree::OptionValue
            end

            def serializer_class
              Spree.api.admin_option_value_serializer
            end

            def set_parent
              @parent = Spree::OptionType.for_store(current_store).find_by_prefix_id!(params[:option_type_id])
              authorize!(:update, @parent)
            end

            def option_additions_seller
              nil
            end

            def add_option
              option_additions.add_option_value(@parent, **addition_params.slice(:label, :name, :color_code))
            end
          end
        end
      end
    end
  end
end
