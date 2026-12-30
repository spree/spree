module Spree
  module Api
    module V3
      module Admin
        module Customers
          class StoreCreditsController < BaseController
            # Store credits gate on their own scope rather than the parent's
            # `:customers`, so a store-credit integration key doesn't need
            # broad customer access.
            scoped_resource :store_credits

            request_params :customer_store_credit do |body|
              body.attribute :amount, :decimal, required: true, on: :create, example: '50.00'
              body.attribute :currency, :currency, required: true, on: :create, only: :create, example: 'USD'
              body.attribute :memo, :string
            end

            # POST /api/v3/admin/customers/:customer_id/store_credits
            def create
              @resource = @parent.store_credits.new(store_credit_attributes)
              @resource.created_by = current_actor
              @resource.store ||= current_store
              authorize_resource!(@resource, :create)

              if @resource.save
                render json: serialize_resource(@resource), status: :created
              else
                render_validation_error(@resource.errors)
              end
            end

            # PATCH /api/v3/admin/customers/:customer_id/store_credits/:id
            def update
              authorize_resource!(@resource)

              # The row lock is held from the check to the write. A seller's
              # reversal reads the amount under the same lock, so it cannot be
              # written for an amount this request then replaces.
              @resource.with_lock do
                # The dashboard sends the amount back with every edit, so only
                # one that differs is a change.
                @resource.assign_attributes(store_credit_attributes)
                next if @resource.amount_changed? && render_locked('Cannot change amount on')

                if @resource.save
                  render json: serialize_resource(@resource.reload)
                else
                  render_validation_error(@resource.errors)
                end
              end
            end

            # DELETE /api/v3/admin/customers/:customer_id/store_credits/:id
            def destroy
              authorize_resource!(@resource)

              @resource.with_lock do
                next if render_locked('Cannot delete')

                @resource.destroy
                head :no_content
              end
            end

            protected

            # A customer moved from a multi-store install may hold another
            # store's credits, so only this store's show.
            def scope
              @parent.store_credits.for_store(current_store)
            end

            def model_class
              Spree::StoreCredit
            end

            def serializer_class
              Spree.api.admin_store_credit_serializer
            end

            private

            # A credit that was spent, or that a seller's earning was reduced
            # for, records money that moved, so its amount stays and it stays.
            #
            # @return [Boolean] true when the request was refused
            def render_locked(refusal)
              code, reason = if @resource.amount_used.positive?
                               ['store_credit_in_use', 'that has already been used']
                             elsif @resource.taken_from_seller?
                               ['store_credit_taken_from_seller', "that a seller's earning was reduced for"]
                             end
              return false if code.nil?

              render_error(code: code, message: "#{refusal} a store credit #{reason}", status: :unprocessable_content)
              true
            end

            def store_credit_attributes
              params.permit(*declared_permitted_attributes).to_h
            end
          end
        end
      end
    end
  end
end
