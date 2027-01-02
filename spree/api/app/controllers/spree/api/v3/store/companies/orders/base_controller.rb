module Spree
  module Api
    module V3
      module Store
        module Companies
          module Orders
            # Files on one of a company's orders, read only. The order is
            # found among those the caller may list, so a colleague's order is
            # a 404 without `read_company_orders`.
            class BaseController < Companies::BaseController
              include Spree::Api::V3::Store::CompanyOrders
              include Spree::Api::V3::Store::CustomerOrderParent
              include Spree::Api::V3::StreamsPrivateFile

              before_action :set_resource, only: [:download]

              protected

              def set_parent
                @company = find_company
                super
              end

              def order_scope
                company_orders
              end
            end
          end
        end
      end
    end
  end
end
