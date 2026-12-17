module Spree
  module Api
    module V3
      module Admin
        class OptionValueSerializer < V3::OptionValueSerializer
          typelize metadata: 'Record<string, unknown>',
                   created_by_id: [:string, nullable: true],
                   created_by_type: [:string, nullable: true, enum: Spree::Actor::BUILT_IN_KINDS, enum_type_name: 'ActorKind']

          attributes :metadata,
                     created_at: :iso8601, updated_at: :iso8601

          # A seller, a staff member or an API key. Staff only: one seller
          # must not learn what another added.
          actor_attributes :created_by

          one :option_type,
              resource: proc { Spree.api.admin_option_type_serializer },
              if: proc { expand?('option_type') }

          expandable_custom_fields admin: true
        end
      end
    end
  end
end
