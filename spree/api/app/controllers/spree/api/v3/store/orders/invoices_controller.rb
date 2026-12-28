module Spree
  module Api
    module V3
      module Store
        module Orders
          # The buyer's invoices, receipts and credit notes on their order.
          class InvoicesController < Store::ResourceController
            include Spree::Api::V3::Store::CustomerOrderParent
            include Spree::Api::V3::StreamsPrivateFile

            accepts_customer_grant 'dev.ucp.shopping.order:read', only: %i[index download]

            before_action :set_resource, only: [:download]

            protected

            def model_class
              Spree::Invoice
            end

            def serializer_class
              Spree.api.invoice_serializer
            end

            def scope
              @parent.invoices
            end

            def collection_includes
              [:issuer, { file_attachment: :blob }]
            end

            def read_actions
              %w[index download]
            end
          end
        end
      end
    end
  end
end
