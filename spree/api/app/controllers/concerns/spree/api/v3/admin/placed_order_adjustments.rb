module Spree
  module Api
    module V3
      module Admin
        # Discounts and fees on a placed order, each write a one-action order
        # change. Including controllers define `CHANGE_ATTRIBUTES`: what a change
        # records about the row, mapped to the name its action gives it.
        #
        # Rows are read again under the order lock, so a change is compared with
        # and records the row as it is, not as it was before another request.
        module PlacedOrderAdjustments
          extend ActiveSupport::Concern

          private

          # Records only what the request changes; one that changes nothing
          # answers the row as it stands.
          def update_placed_order_row(row_name, attributes, update_service)
            @resource.reload.assign_attributes(attributes)
            return render_validation_error(@resource.errors) if @resource.invalid?

            changes = @resource.slice(@resource.changed & self.class::CHANGE_ATTRIBUTES.keys).
                      to_h { |name, value| [self.class::CHANGE_ATTRIBUTES[name], value] }
            # Not restore_attributes, which keeps the records a nested extension
            # attribute built; the write below would then save them twice.
            @resource.reload

            if changes.any?
              result = apply_change(kind: "update_#{row_name}", row_name => @resource, extension_attributes: extension_attributes, **changes)
              return render_change_error(result) if result.failure?
            elsif extension_attributes.any?
              # Not recorded, but refused when a recorded change would be.
              refusal = Spree::OrderChanges::Begin.refusal_for(@parent)
              return render_service_error(refusal, code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:validation_error]) if refusal

              result = update_service.call(order: @parent, row_name => @resource, attributes: extension_attributes)
              return render_validation_error(@resource.errors) if result.failure?
            end

            render json: serialize_resource(@resource.reload)
          end

          def remove_placed_order_row(row_name)
            result = apply_change(kind: "remove_#{row_name}", row_name => @resource.reload)
            result.success? ? head(:no_content) : render_change_error(result)
          end

          # What an extension permits on the row, which an order change does not record.
          def extension_attributes
            permitted_params.except(*self.class::CHANGE_ATTRIBUTES.keys).to_h
          end

          def apply_change(**action)
            Spree.order_change_apply_service.call(order: @parent, actions: [action], requested_by: current_actor)
          end

          # A refusal reads as it does on a draft, whichever path wrote the row.
          def render_change_error(result)
            render_result_error(result, code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:validation_error])
          end
        end
      end
    end
  end
end
