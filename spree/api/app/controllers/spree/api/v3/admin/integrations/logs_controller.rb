module Spree
  module Api
    module V3
      module Admin
        module Integrations
          # The calls an integration recorded with Spree::Integration#log_call,
          # newest first, and one call with its request and response. Read-only:
          # rows are written by the integration and deleted by
          # Spree::Integrations::PurgeLogsJob.
          class LogsController < ResourceController
            scoped_resource :integrations

            protected

            def model_class
              Spree::IntegrationLog
            end

            def serializer_class
              Spree.api.admin_integration_log_serializer
            end

            def parent_association
              :logs
            end

            def set_parent
              @parent = current_store.integrations.accessible_by(current_ability, parent_ability_action).
                        find_by_prefix_id!(params[:integration_id])
              authorize_parent!(@parent)
            end

            def apply_collection_sort(collection)
              collection.newest_first
            end

            def serializer_params
              super.merge(with_bodies: action_name == 'show')
            end
          end
        end
      end
    end
  end
end
