module Spree
  module Api
    module V3
      module Admin
        # Admin API Category Serializer
        # Full category data including admin-only fields
        class CategorySerializer < V3::CategorySerializer
          include Concerns::ExternalReferencesAttribute

          include Spree::Api::V3::Admin::Translatable

          typelize pretty_name: :string, lft: :number, rgt: :number, products_count: :number,
                   metadata: 'Record<string, unknown>'

          attributes :metadata, :pretty_name, :lft, :rgt, :products_count,
                     created_at: :iso8601, updated_at: :iso8601

          # Override inherited associations to use admin serializers
          one :parent,
              resource: proc { Spree.api.admin_category_serializer },
              if: proc { expand?('parent') }

          many :children,
               resource: proc { Spree.api.admin_category_serializer },
               if: proc { expand?('children') }

          many :ancestors,
               proc { |ancestors| ancestors.preload_associations_lazily },
               resource: proc { Spree.api.admin_category_serializer },
               if: proc { expand?('ancestors') }

          many :publications,
               resource: proc { Spree.api.admin_category_publication_serializer },
               if: proc { expand?('publications') }

          expandable_custom_fields admin: true
        end
      end
    end
  end
end
