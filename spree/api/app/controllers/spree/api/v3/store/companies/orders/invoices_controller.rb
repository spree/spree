module Spree
  module Api
    module V3
      module Store
        module Companies
          module Orders
            # The invoices, receipts and credit notes on a company's order.
            # `read_company_orders` is enough: they are issued for the
            # purchase, and repeat the buyer, addresses and amounts the order
            # already shows.
            class InvoicesController < BaseController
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
            end
          end
        end
      end
    end
  end
end
