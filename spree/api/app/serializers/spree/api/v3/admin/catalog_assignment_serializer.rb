module Spree
  module Api
    module V3
      module Admin
        class CatalogAssignmentSerializer < V3::BaseSerializer
          typelize catalog_id: :string, assignable_type: [:string, enum: Spree::CatalogAssignment::ASSIGNABLE_TYPES.map { |type| Spree::Base.polymorphic_api_type(type) }, enum_type_name: 'CatalogAssignableType'], assignable_id: :string,
                   assignable_name: [:string, nullable: true]

          attributes created_at: :iso8601

          attribute :catalog_id do |assignment|
            assignment.catalog.prefixed_id
          end

          # The client-facing type vocabulary: 'company', 'customer_group' —
          # never Ruby class names.
          attribute :assignable_type do |assignment|
            assignment.assignable_type.demodulize.underscore
          end

          prefixed_id_attributes :assignable

          # A company's or a customer group's name is customer data, shown
          # only to a caller who may read customers.
          attribute :assignable_name do |assignment|
            assignment.assignable.try(:name) if params[:customer_records]
          end
        end
      end
    end
  end
end
