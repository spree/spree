module Spree
  module Api
    module V3
      module Admin
        # Shared anti-amplification guards for everything that hands out
        # authority: role grants (admin_users#update, invitations#create),
        # role permission edits (roles#create/#update), and API-key minting.
        #
        # The common rule: a caller may only grant — or take away — authority
        # they effectively hold, compared as expanded catalog keys. A JWT
        # staffer's grant is the union of their store-scoped roles' keys; a
        # secret key's grant is its scopes. Admin-role holders are unbounded;
        # the literal `admin` role is additionally grantable only by admins.
        module RoleGrantGuard
          extend ActiveSupport::Concern

          private

          # @param role_ids [Array<Integer,String>] resolved (decoded) role ids
          # @param require_role_management [Boolean] also require CanCanCan
          #   authority to create a RoleUser. Set by `admin_users#update`, whose
          #   own authorization is only `:update` on the user; the invitations
          #   flow leaves it off (its gate is `manage Invitation`).
          # @return [Boolean] true if the request was rejected (caller should return)
          def reject_unauthorized_role_grant!(role_ids, require_role_management: false)
            # The management gate runs whenever a role mutation is attempted —
            # before resolving ids, and even for an empty list — so passing
            # unknown ids, or none at all, can't slip the reconciliation (which
            # would still remove the user's current roles) past a caller
            # without role-management authority.
            return true if require_role_management && reject_without_role_management!
            return false if role_ids.blank?

            roles = current_store.roles.where(id: role_ids.map(&:to_s)).to_a
            return false if roles.empty?

            return true if reject_admin_role_grant!(roles)
            return true if reject_privilege_escalating_grant!(roles)

            false
          end

          # Removing a role is bounded like granting it: a caller may only take
          # away authority they could hand out, so a staff member who can
          # manage staff cannot strip the admin role from the store's owners.
          # The store also keeps at least one admin, whoever asks.
          #
          # @param user [Object] whose roles are being removed
          # @param roles [Array<Spree::Role>] the store roles being removed
          # @return [Boolean] true if the request was rejected (caller should return)
          def reject_unauthorized_role_removal!(user, roles)
            return false if roles.empty?

            if roles.any?(&:admin?)
              return deny_role_grant!('You cannot remove the admin role.') unless caller_holds_admin_role?
              return deny_role_grant!('The store must keep at least one admin.') if last_admin?(user)
            end

            return false if caller_holds_admin_role?

            beyond_own = roles.reject { |role| excess_permission_keys(role.permissions).empty? }
            return false if beyond_own.empty?

            deny_role_grant!("You cannot remove roles beyond your own privileges: #{beyond_own.map(&:name).join(', ')}")
          end

          # Rejects granting permission keys beyond the caller's own — used by
          # roles#create on the requested `permissions` array.
          #
          # @param keys [Array<String>]
          # @return [Boolean] true if the request was rejected
          def reject_unauthorized_permission_grant!(keys)
            excess = excess_permission_keys(keys)
            return false if excess.empty?

            deny_role_grant!(
              "You cannot grant permissions beyond your own: #{excess.join(', ')}",
              details: { excess_permissions: excess }
            )
          end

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

          # The requested keys (expanded) the caller does not hold. Empty when
          # the caller is unbounded.
          #
          # @param keys [Array<String>]
          # @return [Array<String>]
          def excess_permission_keys(keys)
            return [] if caller_holds_admin_role?

            Spree.permissions.expand_keys(keys) - caller_permission_keys
          end

          # For API-key principals CanCanCan is permissive (ScopedAuthorization is
          # their gate), so this only constrains JWT admins.
          def reject_without_role_management!
            return false if scope_limited_principal?
            return false if can?(:create, Spree::RoleUser)

            deny_role_grant!('You are not authorized to assign roles.')
          end

          def reject_admin_role_grant!(roles)
            return false unless roles.any?(&:admin?)
            return false if caller_holds_admin_role?

            deny_role_grant!('You cannot grant the admin role.')
          end

          # A role is grantable when the caller holds every key it carries.
          def reject_privilege_escalating_grant!(roles)
            return false if caller_holds_admin_role?

            escalating = roles.reject { |role| excess_permission_keys(role.permissions).empty? }
            return false if escalating.empty?

            deny_role_grant!("You cannot grant roles beyond your own privileges: #{escalating.map(&:name).join(', ')}")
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

          def deny_role_grant!(message, details: nil)
            render_error(
              code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:access_denied],
              message: message,
              status: :forbidden,
              details: details
            )
            true
          end
        end
      end
    end
  end
end
