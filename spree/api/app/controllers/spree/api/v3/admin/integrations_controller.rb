module Spree
  module Api
    module V3
      module Admin
        # Credential records for provider gems (delivery rates, tax, ...) —
        # one per (store, type). The types endpoint is the dashboard's
        # gallery source; activation is verified by the model
        # (verify-before-activate), so a failed connection surfaces as a
        # plain 422 on `active`.
        class IntegrationsController < ResourceController
          include Spree::Api::V3::Admin::SubclassedResource

          scoped_resource :integrations

          subclassed_via -> { Spree::Integration.registered_classes },
                         unknown_type_error: 'unknown_integration_type'

          request_params :integration do |body|
            body.attribute :type, :string,
              required: true,
              only: :create,
              example: 'carrier',
              description: 'Wire shorthand from the integration types endpoint.'
            body.attribute :active, :boolean,
              description: 'Activating runs the connection check, and a failed check is a 422.'
            body.attribute :preferences, :hash,
              description: 'Credential values. Secret preferences come back masked, and sending a masked value back keeps the stored secret.'
          end

          # GET /api/v3/admin/integrations/types
          # Pure registry discovery — which integrations are installed and how
          # they're configured. Deliberately carries no per-store connected
          # state: clients cache this long-lived and read live connection
          # state from the integrations list instead.
          def types
            authorize! :create, model_class

            render json: { data: serialize_types(Spree::Integration.discovery_entries, Spree.api.admin_integration_type_definition_serializer) }
          end

          # POST /api/v3/admin/integrations/:id/test
          # Live connection check; saves no settings, though a type with a call log records the check's calls.
          def test
            @resource = find_resource
            authorize_resource!(@resource, :update)

            connected = @resource.can_connect?
            render json: Spree.api.admin_integration_connection_result_serializer.new(
              { connected: connected, error_message: connected ? nil : @resource.connection_error_message }
            ).to_h
          end

          protected

          def model_class
            Spree::Integration
          end

          def serializer_class
            Spree.api.admin_integration_serializer
          end

          # The call log counts cost two queries a record, so a list leaves them out.
          def serializer_params
            super.merge(with_call_log_counts: action_name == 'show')
          end

          def permitted_params
            params.permit(*permitted_attributes)
          end

          # `types` is read-only discovery — maps to the read scope.
          def read_actions
            super + %w[types]
          end

          private

          def build_subclassed_resource(klass, attrs)
            current_store.integrations.build(attrs.merge(type: klass.sti_name))
          end
        end
      end
    end
  end
end
