module Spree
  module Api
    module V3
      module Admin
        module PaymentMethods
          # The runs of "Link saved cards" on a payment method, newest first,
          # for a client to poll one and show the last one's report. A report
          # lists customer emails, so reading it also needs the customers read
          # permission.
          class SavedCardSyncsController < ResourceController
            scoped_resource :settings

            before_action :require_customers_permission

            protected

            def model_class
              Spree::SavedCardSync
            end

            def serializer_class
              Spree.api.admin_saved_card_sync_serializer
            end

            def parent_association
              :saved_card_syncs
            end

            def scope
              super.order(created_at: :desc)
            end

            def set_parent
              @parent = current_store.payment_methods.accessible_by(current_ability, :show).
                        find_by_prefix_id!(params[:payment_method_id])
            end

            # A run is read through its payment method; permission on the
            # method is what decides who may read it.
            def authorize_resource!(_resource = @resource, _action = action_name.to_sym)
              authorize!(:show, @parent)
            end

            private

            def require_customers_permission
              # Also asked of the ability, which decides alone when it carries no permission keys.
              return if holds_permission?('read_customers') && current_ability.can?(:read, Spree.customer_class)

              render_missing_permission('read_customers')
            end
          end
        end
      end
    end
  end
end
