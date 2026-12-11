module Spree
  module Api
    module V3
      module Store
        module Carts
          # A registration entered during checkout, overriding whatever the
          # customer's profile holds — the buyer paying through a different
          # company than the one on their account.
          #
          # The override is a copy of the number, not a link: a cart row and a
          # customer row cannot both own one identifier, so this takes `kind` and
          # `value`. A buyer picking from their own registrations (see
          # `GET /store/customers/me/tax_identifiers`) resends the number. The
          # copy is therefore checked in its own right, and does not follow later
          # corrections to the profile — deliberately, since a claim must not
          # change under a sale in progress.
          class TaxIdentifiersController < Store::BaseController
            include Spree::Api::V3::CartResolvable
            include Spree::Api::V3::OrderLock

            before_action :find_cart!

            # Both fields, every time. A PUT carrying only `kind` used to reuse
            # the number already on the cart, relabelling it under a regime it
            # was never issued for — and that claim then drives tax and is
            # frozen onto the order at completion.
            before_action :require_kind_and_value!, only: :update

            request_params('TaxIdentifierParams', action: :update) do |body|
              body.include_attributes Spree::Api::V3::TaxIdentifierRequestSchema
            end

            # GET /api/v3/store/carts/:cart_id/tax_identifier
            #
            # The registration this cart will be taxed against — the override
            # when one was entered, the customer's own otherwise. A checkout page
            # asking what applies wants the answer the provider will get, not
            # whether an override happens to exist.
            def show
              # Without an override the answer is read from the customer's
              # profile or their company, which the cart token does not open.
              return if @cart.tax_identifier.nil? && !authorize_cart_owner!

              resolved = @cart.resolved_tax_identifier
              return head :not_found if resolved.nil?

              render json: serialize_resource(resolved)
            end

            # PUT /api/v3/store/carts/:cart_id/tax_identifier
            #
            # Under the cart's lock, like every write that re-costs the cart, so
            # it waits for a checkout in progress rather than changing the tax
            # of totals already sent to the payment provider.
            def update
              with_order_lock do
                resource = @cart.tax_identifier || @cart.build_tax_identifier
                resource.assign_attributes(permitted_params)

                if resource.save
                  # Tax depends on the registration, so the cart has to be re-costed.
                  @cart.recalculate_totals!
                  render json: serialize_resource(resource), status: resource.previously_new_record? ? :created : :ok
                else
                  render_validation_error(resource.errors)
                end
              end
            end

            # DELETE /api/v3/store/carts/:cart_id/tax_identifier
            #
            # Clears the override only. The customer's own registration is theirs
            # to remove from their profile — a cleared checkout field must not
            # delete it — so a cart with no override of its own reports nothing
            # to delete even when GET returns an inherited one.
            def destroy
              with_order_lock do
                next head :not_found if @cart.tax_identifier.nil?

                @cart.tax_identifier.destroy!
                @cart.reload.recalculate_totals!
                head :no_content
              end
            end

            protected

            def serializer_class
              Spree.api.tax_identifier_serializer
            end

            def permitted_params
              params.permit(*declared_permitted_attributes)
            end

            private

            def require_kind_and_value!
              missing = %i[kind value].select { |field| params[field].blank? }
              return if missing.empty?

              render_error(
                code: ERROR_CODES[:parameter_missing],
                message: "#{missing.join(' and ')} required — a registration is a kind and its number together",
                status: :unprocessable_content
              )
            end
          end
        end
      end
    end
  end
end
