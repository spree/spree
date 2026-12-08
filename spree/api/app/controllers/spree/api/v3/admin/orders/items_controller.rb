module Spree
  module Api
    module V3
      module Admin
        module Orders
          class ItemsController < BaseController
            request_params :line_item do |body|
              body.external_references
              body.attribute :variant_id, :id, required: true, only: :create
              body.attribute :quantity, :integer, example: 1, description: 'Defaults to 1 when adding an item.'
              body.attribute :price, :decimal,
                nullable: true,
                description: "Negotiated unit price. Stamps the line `price_source: 'manual'`, so quantity changes and recalculation never re-price it; an explicit null reverts the line to catalog pricing. Omit to leave pricing alone. Draft (incomplete) orders only."
              body.attribute :options, :hash, only: :create
              body.attribute :metadata, :hash, only: :update
              body.attribute :custom_fields, :array, of: Spree::Api::V3::CustomFieldValueRequestSchema, only: :update, description: <<~TEXT.squish
                Corrects the line's custom field values, each validated against its definition. Blank removes a value;
                fields not named keep theirs.
              TEXT
            end

            # POST /api/v3/admin/orders/:order_id/items
            def create
              with_order_lock do
                result = Spree.order_add_item_service.call(
                  order: @parent,
                  variant: variant,
                  quantity: permitted_params[:quantity] || 1,
                  options: permitted_params[:options] || {},
                  **manual_price_arguments
                )

                if result.success?
                  render json: serialize_resource(result.value), status: :created
                else
                  render_order_item_error(result, default_code: ERROR_CODES[:insufficient_stock])
                end
              end
            end

            # PATCH /api/v3/admin/orders/:order_id/items/:id
            def update
              with_order_lock do
                result = Spree.order_update_item_service.call(
                  order: @parent,
                  line_item: @resource,
                  quantity: permitted_params[:quantity],
                  metadata: permitted_params[:metadata]&.to_h,
                  **manual_price_arguments,
                  **custom_field_arguments
                )

                if result.success?
                  render json: serialize_resource(@resource.reload)
                else
                  render_order_item_error(result, default_code: ERROR_CODES[:invalid_quantity])
                end
              end
            end

            # DELETE /api/v3/admin/orders/:order_id/items/:id
            def destroy
              with_order_lock do
                result = Spree.order_remove_line_item_service.call(
                  order: @parent,
                  line_item: @resource
                )

                if result.success?
                  head :no_content
                else
                  render_order_item_error(result, default_code: ERROR_CODES[:processing_error])
                end
              end
            end

            protected

            def model_class
              Spree::LineItem
            end

            def serializer_class
              Spree.api.admin_line_item_serializer
            end

            def parent_association
              :line_items
            end

            def permitted_params
              params.permit(*permitted_attributes)
            end

            private

            # price is tri-state — absent leaves pricing alone, an amount
            # negotiates the line, an explicit null reverts to catalog
            # pricing — so it is forwarded only when the request carried the
            # key, which also keeps custom services without the keyword
            # working for every other request.
            def manual_price_arguments
              return {} unless params.key?(:price)

              { price: permitted_params[:price] }
            end

            def variant
              @variant ||= current_store.variants.find_by_prefix_id!(permitted_params[:variant_id])
            end

            # Forwarded only when sent, so a custom update service without the
            # keyword keeps working for every other request.
            def custom_field_arguments
              params.key?(:custom_fields) ? { custom_fields: permitted_params[:custom_fields] } : {}
            end

            # Renders a failed add/update with a code inferred from symbolic errors.
            #
            # @param result [Spree::ServiceModule::Result] failed service outcome
            # @param default_code [String] fallback when the error carries no symbol
            def render_order_item_error(result, default_code:)
              error = result.error
              errors = error.respond_to?(:value) ? error.value : error
              code = infer_line_item_error_code(errors, default: default_code)

              render_service_error(error, code: code)
            end
          end
        end
      end
    end
  end
end
