module Spree
  module Api
    module V3
      module Admin
        # Admin CRUD for the store's brands. Deleting a brand keeps its
        # products and clears their brand.
        class BrandsController < ResourceController
          scoped_resource :brands

          request_params :brand do |body|
            body.attribute :name, :string, required: true, on: :create, example: 'Bosch'
            body.attribute :slug, :string,
                           example: 'bosch',
                           description: 'Unique within the store. Generated from the name when left out; renaming the brand keeps it.'
            body.attribute :metadata, :hash, nullable: true
            body.attribute :custom_fields, :array, of: Spree::Api::V3::CustomFieldValueRequestSchema,
                                                   description: 'Custom field values, each validated against its definition.'
          end

          protected

          def model_class
            Spree::Brand
          end

          def serializer_class
            Spree.api.admin_brand_serializer
          end

          def permitted_params
            params.permit(*permitted_attributes)
          end

          # Alphabetical unless the caller sorts.
          def apply_collection_sort(collection)
            return super if sort_param.present?

            collection.alphabetical
          end
        end
      end
    end
  end
end
