module Spree
  module Api
    module V3
      module Seller
        module Dashboard
          # How this seller's sales went in a period, over their own orders.
          #
          # The metrics are fixed here rather than asked for. Some registered
          # metrics and dimensions describe the marketplace's customers across
          # every seller, so a seller never composes a query of their own.
          class SalesController < Seller::BaseController
            METRICS = %w[total_sales orders average_order_value units_sold customers].freeze

            scoped_resource :dashboard, also: :orders

            rescue_from Spree::Reporting::InvalidQuery, with: :render_invalid_query

            # GET /api/v3/seller/dashboard/sales
            def show
              authorize! :read, Spree::Order

              query = Spree::Reporting::Query.new(
                store: current_store,
                seller: current_seller,
                params: {
                  metrics: METRICS,
                  dimensions: [{ name: 'completed_at', grain: 'day' }],
                  compare: 'previous_period',
                  time_range: { since: params[:since], until: params[:until] },
                  currency: requested_currency
                }
              )

              render json: ReportingResultSerializer.new(query.execute, params: serializer_params).to_h
            end

            private

            def requested_currency
              return if params[:currency].blank?

              code = params[:currency].to_s.upcase
              return code if current_store.supported_currencies_list.map(&:iso_code).include?(code)

              raise Spree::Reporting::InvalidQuery, "#{code} is not a currency this store sells in"
            end

            def render_invalid_query(error)
              render_error(code: 'invalid_reporting_query', message: error.message, status: :unprocessable_content)
            end
          end
        end
      end
    end
  end
end
