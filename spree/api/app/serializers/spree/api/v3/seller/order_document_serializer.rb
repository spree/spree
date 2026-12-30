module Spree
  module Api
    module V3
      module Seller
        class OrderDocumentSerializer < Admin::OrderDocumentSerializer
          # The buyer's customer account and the operator's staff are not the
          # seller's to know; `uploaded_by_customer` says whose it is.
          _attributes.delete(:uploaded_by_id)
          _attributes.delete(:uploaded_by_type)

          # A seller changes only what their own team uploaded.
          attribute :can_be_changed do |document|
            document.uploaded_by_type == Spree.admin_user_class.to_s && params[:team_user_ids].to_a.include?(document.uploaded_by_id)
          end

          attribute :download_url do |document|
            next nil unless document.file.attached?

            Spree::Core::Engine.routes.url_helpers.download_api_v3_seller_order_document_path(
              order_id: document.order.prefixed_id, id: document.prefixed_id
            )
          end
        end
      end
    end
  end
end
