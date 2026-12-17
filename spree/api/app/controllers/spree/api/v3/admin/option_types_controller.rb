module Spree
  module Api
    module V3
      module Admin
        class OptionTypesController < ResourceController
          scoped_resource :products

          request_params :option_type do |body|
            body.attribute :name, :string, example: 'color',
                                           description: 'Made from the label when left out of a create. Left out of an update, the name is kept.'
            body.attribute :label, :string, required: true, on: :create, example: 'Color'
            body.attribute :position, :integer
            body.attribute :filterable, :boolean
            body.attribute :kind, :string, choices: Spree::OptionType::KINDS
            body.attribute :option_values, :array,
                           as: 'OptionValueParams',
                           description: 'Inline option values. Values left out of the list on update are destroyed, so send ' \
                                        'the full set every time. A value a variant uses cannot be left out: rename it instead. ' \
                                        'To add one value, use `POST /option_types/{option_type_id}/option_values`, which ' \
                                        'keeps values added since you loaded the list.' do |option_value|
              option_value.attribute :id, :id, description: 'Present for existing values. Omit to create a new one.'
              option_value.attribute :name, :string, example: 'red'
              option_value.attribute :label, :string, example: 'Red'
              option_value.attribute :position, :integer
              option_value.attribute :color_code, :string,
                nullable: true,
                example: '#FF0000',
                description: "Hex color. Only meaningful when the option type's `kind` is `color_swatch`."
              option_value.attribute :image_signed_id, :string,
                nullable: true,
                description: 'A `signed_id` from `files.upload()`, or null to remove the image.'
            end
          end

          protected

          def model_class
            Spree::OptionType
          end

          def serializer_class
            Spree.api.admin_option_type_serializer
          end

          def scope_includes
            values = expand_list.include?('option_values.created_by') ? { option_values: :created_by } : :option_values
            [values, (:created_by if expand_list.include?('created_by'))].compact
          end

          # Values the list creates record who added them, as a value added
          # on its own does.
          def save_and_render(resource, **)
            resource.option_values.each { |value| value.created_by ||= current_actor if value.new_record? }
            super
          end

          # Values created or changed by this write were never loaded with
          # their swatches, so fetch every value's image in one query before
          # rendering.
          def serialize_resource(resource)
            if expand_list.include?('option_values')
              ActiveRecord::Associations::Preloader.new(
                records: resource.option_values.to_a,
                associations: { image_attachment: :blob }
              ).call
            end
            super
          end

          def permitted_params
            params.permit(*permitted_attributes)
          end
        end
      end
    end
  end
end
