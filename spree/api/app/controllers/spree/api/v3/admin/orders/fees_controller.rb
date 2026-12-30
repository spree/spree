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
            scoped_resource :orders

            CHANGE_ATTRIBUTES = %w[label amount kind].freeze
            private_constant :CHANGE_ATTRIBUTES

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
                next update_placed_order_fee if @parent.completed?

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
                if @parent.completed?
                  # Read again under the lock, so the change keeps what the fee last said.
                  result = apply_change(kind: 'remove_fee', fee: @resource.reload)
                  next result.success? ? head(:no_content) : render_change_error(result)
                end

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
                                    line_item: fee.line_item, fulfillment: fee.fulfillment, fee_attributes: extension_attributes)
              return render_change_error(result) if result.failure?

              render json: serialize_resource(result.value.actions.sole.fee), status: :created
            end

            # Records only what the request changes; one that changes nothing
            # answers the fee as it stands. Compared with the fee as it is under
            # the lock, not as it was before waiting for another request.
            def update_placed_order_fee
              @resource.reload.assign_attributes(permitted_params)
              return render_validation_error(@resource.errors) if @resource.invalid?

              changes = @resource.slice(@resource.changed & CHANGE_ATTRIBUTES).symbolize_keys
              changes[:fee_kind] = changes.delete(:kind) if changes.key?(:kind)
              # Not restore_attributes, which keeps the records a nested extension
              # attribute built; the write below would then save them twice.
              @resource.reload

              if changes.any?
                result = apply_change(kind: 'update_fee', fee: @resource, fee_attributes: extension_attributes, **changes)
                return render_change_error(result) if result.failure?
              elsif extension_attributes.any?
                result = Spree.order_fee_update_service.call(order: @parent, fee: @resource, attributes: extension_attributes)
                return render_validation_error(@resource.errors) if result.failure?
              end

              render json: serialize_resource(@resource.reload)
            end

            # What an extension permits on a fee, which an order change does not record.
            def extension_attributes
              permitted_params.except(*CHANGE_ATTRIBUTES).to_h
            end

            def apply_change(**action)
              Spree.order_change_apply_service.call(order: @parent, actions: [action], requested_by: current_actor)
            end

            def render_change_error(result)
              render_result_error(result, code: ERROR_CODES[:validation_error])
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
