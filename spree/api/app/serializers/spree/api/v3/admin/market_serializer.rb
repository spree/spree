module Spree
  module Api
    module V3
      module Admin
        class MarketSerializer < V3::MarketSerializer
          # The Store API keeps this deprecated name until 6.5.
          _attributes.delete(:country_isos)

          typelize tax_provider: [:string, nullable: true, comment: 'Tax provider; null uses the store default. Built-in: internal. Provider gems register more.']
          typelize business_entity_id: [:string, nullable: true]

          attributes created_at: :iso8601, updated_at: :iso8601

          # Which tax engine computes for this market. Nil means the store-wide
          # default; the selectable values come from /admin/tax_providers.
          api_type_attributes :tax_provider

          preference_attributes Spree::Market

          # Nil means the store's default business entity.
          prefixed_id_attributes :business_entity

          many :countries,
               resource: proc { Spree.api.admin_country_serializer },
               if: proc { expand?(:countries) }
        end
      end
    end
  end
end
