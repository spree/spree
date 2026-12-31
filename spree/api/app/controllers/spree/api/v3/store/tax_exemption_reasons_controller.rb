module Spree
  module Api
    module V3
      module Store
        # The reasons a company can give when it sends an exemption
        # certificate. For signed-in customers: guests have no company.
        class TaxExemptionReasonsController < Store::BaseController
          prepend_before_action :require_authentication!

          # GET /api/v3/store/tax_exemption_reasons
          #
          # Not paginated: a store has a handful of reasons.
          def index
            reasons = current_store.tax_exemption_reasons.where(active: true).order(:name, :id)

            render json: { data: reasons.map { |reason| Spree.api.tax_exemption_reason_serializer.new(reason).to_h } }
          end
        end
      end
    end
  end
end
