module Spree
  module Api
    module V3
      module Admin
        class OptionValueSerializer < V3::OptionValueSerializer
          include Spree::Api::V3::Admin::AddedBySeller

          typelize metadata: 'Record<string, unknown>'

          attributes :metadata,
                     created_at: :iso8601, updated_at: :iso8601

          one :option_type,
              resource: proc { Spree.api.admin_option_type_serializer },
              if: proc { expand?('option_type') }

          expandable_custom_fields admin: true
        end
      end
    end
  end
end
