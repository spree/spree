module Spree
  module Api
    module V3
      module Admin
        # Staff roles and their catalog permissions (docs/plans/6.0-admin-rbac.md).
        # A role belongs to what it governs, so this surface reads and writes
        # the current store's own roles; one owned by another resource — a
        # marketplace seller's — belongs to that panel. Protection of the admin
        # role and host-locked rows lives on the model (`mutable` guards,
        # `can_be_deleted?`).
        class RolesController < ResourceController
          include Spree::Api::V3::Admin::RoleGrantGuard

          scoped_resource :staff

          request_params :role do |body|
            body.attribute :name, :string,
              required: true, on: :create,
              example: 'order_manager',
              description: 'Unique role name, the machine identifier shown capitalized in the dashboard.'
            body.attribute :description, :string, nullable: true, example: 'Handles daily orders'
            # A caller may only grant or remove permissions they hold themselves.
            body.attribute :permissions, :array, of: :string,
                                                 example: %w[write_orders read_customers],
                                                 description: 'Permission keys (`read_orders`, `write_products`, ...) from the permissions ' \
                                                              'endpoint. You can only grant or remove keys you hold yourself.'
          end

          # POST /api/v3/admin/roles
          # A caller may only grant permissions they effectively hold — the
          # same anti-amplification rule as role grants and API-key minting.
          def create
            return if reject_unauthorized_permission_grant!(requested_permissions)

            super
          end

          # PATCH /api/v3/admin/roles/:id
          # The keys the edit adds are bounded like a grant and the keys it
          # drops like a removal — otherwise a caller who could not take a
          # role away from its holders could empty it under them instead.
          #
          # Checked and saved under one row lock, so the keys the check
          # compares against are the keys the save replaces. Otherwise an
          # admin's edit landing in between would let the stale comparison
          # write a removed key back.
          def update
            return super unless params.key?(:permissions)

            @resource.with_lock do
              super unless reject_unauthorized_permission_change!(@resource, requested_permissions)
            end
          end

          protected

          def model_class
            Spree::Role
          end

          def serializer_class
            Spree.api.admin_role_serializer
          end

          # The store's own roles. A role belonging to another resource — a
          # marketplace seller's — is managed from that panel and never appears
          # in the staff role picker.
          def scope
            current_store.roles.accessible_by(current_ability, :show)
          end

          def collection_includes
            [:role_users]
          end

          # Roles created here belong to the store being administered. The base
          # builder stamps `store`, which a role does not have — its owner is
          # polymorphic — so it would leave the resource unset.
          def build_resource
            current_store.roles.build(permitted_params)
          end

          def permitted_params
            params.permit(*permitted_attributes)
          end

          private

          def requested_permissions
            Array(params[:permissions]).map(&:to_s).reject(&:blank?)
          end
        end
      end
    end
  end
end
