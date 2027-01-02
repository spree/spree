module Spree
  module Api
    module V3
      module Store
        module Companies
          module Orders
            # The documents on a company's order: those staff shared, and the
            # buyer's own uploads for the buyer alone.
            class DocumentsController < BaseController
              protected

              def model_class
                Spree::OrderDocument
              end

              def serializer_class
                Spree.api.order_document_serializer
              end

              def scope
                storefront_access_policy.company_order_documents_scope(@parent, @parent.order_documents.customer_visible)
              end

              def collection_includes
                [{ file_attachment: :blob }]
              end
            end
          end
        end
      end
    end
  end
end
