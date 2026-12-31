module Spree
  module Api
    module V3
      module Seller
        module Dashboard
          # What is waiting on this seller now, counted over their own orders.
          class CountersController < Seller::BaseController
            include V3::Admin::ReportingAuthorization

            scoped_resource :dashboard, also: :orders

            # GET /api/v3/seller/dashboard/counters
            def index
              authorize! :read, Spree::Order

              evaluated = Spree::Reporting::Counters.new(
                store: current_store,
                seller: current_seller,
                allowed: ->(counter) { member_allowed?(counter) }
              )

              render json: { counters: DashboardCounterSerializer.new(evaluated.to_a).serializable_hash }
            end
          end
        end
      end
    end
  end
end
