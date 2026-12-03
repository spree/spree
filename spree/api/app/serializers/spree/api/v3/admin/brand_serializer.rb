module Spree
  module Api
    module V3
      module Admin
        # Admin API Brand serializer — the customer-facing fields plus
        # metadata, timestamps and admin custom fields.
        class BrandSerializer < V3::BrandSerializer
          typelize metadata: 'Record<string, unknown>'

          attributes :metadata, created_at: :iso8601, updated_at: :iso8601

          expandable_custom_fields admin: true
        end
      end
    end
  end
end
