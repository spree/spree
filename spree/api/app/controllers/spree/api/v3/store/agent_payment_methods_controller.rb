module Spree
  module Api
    module V3
      module Store
        # The payment methods shoppers' AI agents can pay with, read without a
        # cart so a store can publish them before anyone shops.
        class AgentPaymentMethodsController < Store::BaseController
          # A store's agent profile is public, so its storefront reads this with
          # no customer, even where shoppers must sign in. Custom fields still
          # wait for the sign-in (see #expand_list).
          allow_guest_storefront_access!

          # GET /api/v3/store/agent_payment_methods
          def index
            scope = current_store.payment_methods.active.storefront_visible
            scope = scope.includes(:storefront_custom_fields) if expand_list.include?('custom_fields')
            payment_methods = scope.select { |payment_method| payment_method.offered_agent_payment_handlers.any? }

            render json: {
              data: payment_methods.map { |payment_method| Spree.api.payment_method_serializer.new(payment_method, params: serializer_params).to_h }
            }
          end

          protected

          def expand_list
            return super if try_spree_current_user.present? || !current_channel&.storefront_login_required?

            super.reject { |name| name.split('.').first == 'custom_fields' }
          end
        end
      end
    end
  end
end
