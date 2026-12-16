module Spree
  module Api
    module V3
      module Admin
        # The staff half of Spree::Api::V3::RoleGrantGuard, for role grants
        # (admin_users#update, invitations#create), role permission edits
        # (roles#create/#update) and API-key minting.
        #
        # A JWT staffer's grant is the union of their store-scoped roles'
        # keys; a secret key's grant is its scopes. Admin-role holders are
        # unbounded; the literal `admin` role is additionally grantable only
        # by admins. Role ids naming none of the store's roles grant nothing.
        module RoleGrantGuard
          extend ActiveSupport::Concern
          include Spree::Api::V3::RoleGrantGuard

          private

          # Rejects changing a role's keys beyond the caller's own — used by
          # roles#update. Only the keys that change are bounded, in both
          # directions: adding one is a grant, and taking one away strips it
          # from everyone who holds the role, which is bounded like removing
          # the role from each of them (see {#reject_unauthorized_role_removal!}).
          # Keys the role already carries and keeps are not the caller's to
          # answer for.
          #
          # @param role [Spree::Role]
          # @param keys [Array<String>] the permissions the role is being set to
          # @return [Boolean] true if the request was rejected
          def reject_unauthorized_permission_change!(role, keys)
            return false if caller_holds_admin_role?

            # Compared expanded, so narrowing `write_x` to `read_x` counts as
            # taking `write_x` away.
            current = Spree.permissions.expand_keys(role.permissions)
            requested = Spree.permissions.expand_keys(keys)
            excess = ((requested - current) | (current - requested)) - caller_permission_keys
            return false if excess.empty?

            deny_role_grant!(
              "You cannot grant or remove permissions beyond your own: #{excess.join(', ')}",
              details: { excess_permissions: excess }
            )
          end

          # For API-key principals CanCanCan is permissive (ScopedAuthorization is
          # their gate), so this only constrains JWT admins.
          def reject_without_role_management!
            return false if scope_limited_principal?
            return false if can?(:create, Spree::RoleUser)

            deny_role_grant!('You are not authorized to assign roles.')
          end

          # The caller's effective grant as expanded catalog keys. A JWT
          # staffer contributes their store-scoped roles' keys; a secret-key
          # principal contributes its scopes (aliases expand against the
          # catalog). An OAuth token narrows its owner's keys to the scopes
          # they approved it for, so an agent connected for staff management
          # cannot hand out the rest of its owner's authority.
          #
          # @return [Array<String>]
          def caller_permission_keys
            @caller_permission_keys ||=
              if scope_limited_principal?
                Spree.permissions.expand_keys(current_api_key.scopes)
              else
                held = owner_permission_keys
                granted = delegated_permission_keys
                granted.nil? ? held : held & granted
              end
          end

          # The caller's roles on this store, fetched once per request,
          # mirroring `Spree::Ability#staff_roles`: a role owned by another
          # resource (a marketplace seller) confers no store-admin authority
          # and must not widen what the caller may grant.
          #
          # @return [Array<Spree::Role>]
          def caller_roles
            return @caller_roles if defined?(@caller_roles)

            user = try_spree_current_user
            @caller_roles =
              if user.respond_to?(:spree_roles)
                user.spree_roles.for_resource(current_store).to_a
              else
                []
              end
          end

          def role_grant_resource
            current_store
          end

          def super_role?(role)
            role.admin?
          end

          def super_role_label
            'admin'
          end

          def caller_holds_super_role?
            caller_holds_admin_role?
          end

          def unbounded_grantor?
            caller_holds_admin_role?
          end

          # The store keeps at least one admin, whoever asks.
          def last_super_role_holder?(user)
            last_admin?(user)
          end

          def last_super_role_message
            'The store must keep at least one admin.'
          end

          def last_admin?(user)
            admin_roles = current_store.roles.select(&:admin?)
            Spree::RoleUser.where(role: admin_roles).where.not(user: user).none?
          end

          # An admin acting through an OAuth token is unbounded only when the
          # token was approved for everything.
          def caller_holds_admin_role?
            return current_api_key.has_scope?('write_all') if scope_limited_principal?
            return false unless owner_holds_admin_role?

            granted = delegated_permission_keys
            granted.nil? || (all_staff_keys - granted).empty?
          end

          def owner_holds_admin_role?
            caller_roles.any?(&:admin?) ||
              try_spree_current_user.try(:spree_admin?, current_store)
          end

          def owner_permission_keys
            return all_staff_keys if owner_holds_admin_role?

            Spree.permissions.expand_keys(caller_roles.flat_map(&:permissions))
          end

          def all_staff_keys
            Spree.permissions.expand_keys(%w[write_all])
          end
        end
      end
    end
  end
end
