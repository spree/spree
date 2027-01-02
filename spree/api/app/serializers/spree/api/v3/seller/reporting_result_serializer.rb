module Spree
  module Api
    module V3
      module Seller
        class ReportingResultSerializer < V3::Admin::ReportingResultSerializer
          one :meta, resource: ReportingResultMetaSerializer
        end
      end
    end
  end
end
