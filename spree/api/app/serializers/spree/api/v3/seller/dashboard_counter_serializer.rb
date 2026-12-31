module Spree
  module Api
    module V3
      module Seller
        class DashboardCounterSerializer < V3::Admin::DashboardCounterSerializer
          typelize key: [:string,
                         comment: 'Registered counter name. The panel translates it; built-in: ' \
                                  'orders_to_fulfill, orders_missing_invoice, open_returns, open_exchanges, open_claims.']
        end
      end
    end
  end
end
