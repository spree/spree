module Spree
  module Api
    module V3
      # Where a buyer downloads a file on an order. The path is under the
      # company when the order was read through one, because /orders answers
      # only whoever placed it.
      module OrderFileDownload
        private

        # @param kind [Symbol] :invoice or :document
        # @param record [Spree::Invoice, Spree::OrderDocument]
        # @return [String]
        def order_file_download_path(kind, record)
          routes = Spree::Core::Engine.routes.url_helpers
          ids = { order_id: record.order.prefixed_id, id: record.prefixed_id }
          company = params[:read_through_company]
          return routes.public_send(:"download_api_v3_store_order_#{kind}_path", **ids) if company.nil?

          routes.public_send(:"download_api_v3_store_company_order_#{kind}_path", company_id: company.prefixed_id, **ids)
        end
      end
    end
  end
end
