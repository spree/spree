module Spree
  module Api
    module V3
      module Admin
        module Orders
          # Typed Spree::Fee rows (surcharge, handling, gift wrap, COD).
          # Full CRUD — all fee rows are admin-managed. Order-level when no
          # line_item/fulfillment target is given. Mutations re-sum the order
          # totals. On a placed order each write is a one-action order change,
          # so it is recorded and waits for no other open change; a draft's
          # rows are written directly.
          class FeesController < BaseController
            include Spree::Api::V3::Admin::PlacedOrderAdjustments

            scoped_resource :orders

            CHANGE_ATTRIBUTES = { 'label' => :label, 'amount' => :amount, 'kind' => :fee_kind }.freeze

            request_params :fee do |body|
              body.attribute :label, :string, required: true, on: :create, example: 'Gift wrap'
              body.attribute :amount, :decimal, required: true, on: :create, example: '4.00'
              body.attribute :kind, :string,
                choices: Spree::Fee::KINDS,
                open: true,
                example: 'gift_wrap',
                description: 'Defaults to `surcharge`.'
              # Resolved through the order by the controller, never assigned.
              body.attribute :line_item_id, :id,
                only: :create,
                nullable: true,
                permit: false,
                description: 'The line item or fulfillment the fee belongs to. Omitted, the fee is order-level.'
              body.attribute :fulfillment_id, :id,
                only: :create,
                nullable: true,
                permit: false,
                description: 'The line item or fulfillment the fee belongs to. Omitted, the fee is order-level.'
            end

            # POST /api/v3/admin/orders/:order_id/fees
            def create
              with_order_lock do
                next create_placed_order_fee if @parent.completed?

                result = Spree.order_fee_create_service.call(order: @parent, attributes: permitted_params.merge(target_attributes))

                if result.success?
                  render json: serialize_resource(result.value), status: :created
                else
                  render_validation_error(result.value.errors)
                end
              end
            end

            # PATCH /api/v3/admin/orders/:order_id/fees/:id
            def update
              with_order_lock do
                next update_placed_order_row(:fee, permitted_params, Spree.order_fee_update_service) if @parent.completed?

                result = Spree.order_fee_update_service.call(order: @parent, fee: @resource, attributes: permitted_params)

                if result.success?
                  render json: serialize_resource(@resource)
                else
                  render_validation_error(@resource.errors)
                end
              end
            end

            # DELETE /api/v3/admin/orders/:order_id/fees/:id
            def destroy
              with_order_lock do
                next remove_placed_order_row(:fee) if @parent.completed?

                Spree.order_fee_destroy_service.call(order: @parent, fee: @resource)
                head :no_content
              end
            end

            protected

            def model_class
              Spree::Fee
            end

            def serializer_class
              Spree.api.admin_fee_serializer
            end

            def scope
              @parent.fees
            end

            def permitted_params
              params.permit(*permitted_attributes)
            end

            def collection_includes
              [:line_item, :fulfillment]
            end

            private

            # Checked as the fee itself first, so a refusal names the same
            # fields as it does on a draft.
            def create_placed_order_fee
              fee = Spree::Fee.new(permitted_params.merge(target_attributes).reverse_merge(kind: 'surcharge').merge(order: @parent))
              return render_validation_error(fee.errors) if fee.invalid?

              result = apply_change(kind: 'add_fee', label: fee.label, amount: fee.amount, fee_kind: fee.kind,
                                    line_item: fee.line_item, fulfillment: fee.fulfillment, extension_attributes: extension_attributes)
              return render_change_error(result) if result.failure?

              render json: serialize_resource(result.value.actions.sole.fee), status: :created
            end

            def target_attributes
              attributes = {}
              attributes[:line_item] = @parent.line_items.find_by_prefix_id!(params[:line_item_id]) if params[:line_item_id].present?
              attributes[:fulfillment] = @parent.fulfillments.find_by_prefix_id!(params[:fulfillment_id]) if params[:fulfillment_id].present?
              attributes
            end
          end
        end
      end
    end
  end
end
