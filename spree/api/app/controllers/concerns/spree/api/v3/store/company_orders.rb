module Spree
  module Api
    module V3
      module Store
        # The orders a member may read through a company, shared by the
        # company's order list and everything read beneath one of them.
        module CompanyOrders
          extend ActiveSupport::Concern

          protected

          # @return [ActiveRecord::Relation] placed orders of the company and
          #   those below it: everyone's with `read_company_orders`, the
          #   caller's own otherwise
          def company_orders
            storefront_access_policy.company_orders_scope(
              @company,
              current_store.orders.complete.where(company_id: @company.self_and_descendants.select(:id))
            )
          end

          # These are other members' orders: gift card codes and download
          # links are the buyer's credentials, not the company's. Who the
          # buyer is, and which company the files are read through, only
          # these endpoints say.
          def serializer_params
            super.merge(hide_credentials: true, show_buyer: true, read_through_company: @company)
          end
        end
      end
    end
  end
end
