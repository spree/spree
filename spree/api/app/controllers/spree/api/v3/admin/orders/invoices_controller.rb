module Spree
  module Api
    module V3
      module Admin
        module Orders
          # An order's invoices, receipts and credit notes: generating one, or
          # uploading one issued in another system.
          class InvoicesController < BaseController
            include Spree::Api::V3::Orders::InvoiceUpload

            request_params 'InvoiceGenerateParams', action: :generate do |body|
              body.attribute :kind, :string,
                             choices: Spree::Invoice::KINDS,
                             description: 'Defaults to an invoice for a business buyer or an open invoice request, otherwise a receipt.'
              body.attribute :amount, :decimal,
                             description: 'The gross amount the credit note credits on the invoice. Defaults to what is left to credit on it.'
              body.attribute :original_invoice_id, :id,
                             nullable: true,
                             description: "The invoice or receipt a credit note corrects. Defaults to the order's invoice, or its receipt."
            end

            # POST /api/v3/admin/orders/:order_id/invoices/generate — issues
            # the document from the order: numbered from the business entity's
            # series, with a generated PDF.
            def generate
              authorize_resource!(@parent.invoices.new, :create)
              original = params[:original_invoice_id].presence &&
                         @parent.invoices.find_by_prefix_id!(params[:original_invoice_id])

              result = Spree.invoice_generate_workflow.call(
                order: @parent, kind: params[:kind].presence, amount: params[:amount].presence,
                original_invoice: original, issued_by: current_actor
              )

              render_result(result, status: :created)
            end

            protected

            def serializer_class
              Spree.api.admin_invoice_serializer
            end
          end
        end
      end
    end
  end
end
