module Spree
  module Api
    module V3
      module Admin
        class DigitalLinkSerializer < V3::DigitalLinkSerializer
          typelize revoked_at: [:string, nullable: true]

          attributes revoked_at: :iso8601, created_at: :iso8601, updated_at: :iso8601
        end
      end
    end
  end
end
