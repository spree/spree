module Spree
  module Api
    module V3
      # Shared anti-amplification rules for everything that hands out
      # authority over a resource's team: role grants, invitations and their
      # acceptance links, and taking a role away.
      #
      # The common rule: a caller may only grant — or take away — authority
      # they effectively hold, compared as expanded catalog keys. Each
      # resource's own super-role (a store's `admin`, a seller's owner role) is
      # grantable, and removable, only by someone who holds it.
      #
      # The staff and seller halves (Admin::RoleGrantGuard,
      # Seller::RoleGrantGuard) say whose roles these are, what the caller
      # holds and which role is the super-role.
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

          ids = role_ids.map(&:to_s).uniq
          roles = role_grant_resource.roles.where(id: ids).to_a
          return true if roles.size < ids.size && reject_unknown_role_grant!
          return false if roles.empty?

          return true if reject_super_role_grant!(roles)
          return true if reject_privilege_escalating_grant!(roles)

          false
        end

        # Removing a role is bounded like granting it: a caller may only take
        # away authority they could hand out, so a member who can manage the
        # team cannot strip the super-role from its holders. Holders of the
        # super-role may take away anything.
        #
        # @param user [Object, nil] whose roles are being removed; nil when
        #   withdrawing an invitation nobody has accepted
        # @param roles [Array<Spree::Role>] the resource's roles being removed
        # @return [Boolean] true if the request was rejected (caller should return)
        def reject_unauthorized_role_removal!(user, roles)
          return false if roles.empty?

          if roles.any? { |role| super_role?(role) }
            return deny_role_grant!("You cannot remove the #{super_role_label} role.") unless caller_holds_super_role?
            return deny_role_grant!(last_super_role_message) if user && last_super_role_holder?(user)
          end

          return false if caller_holds_super_role?

          beyond_own = roles.reject { |role| bounded_excess_keys(role_grant_keys(role)).empty? }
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

        # The requested keys (expanded) the caller does not hold. Empty when
        # the caller is unbounded.
        #
        # @param keys [Array<String>]
        # @return [Array<String>]
        def excess_permission_keys(keys)
          return [] if unbounded_grantor?

          Spree.permissions.expand_keys(keys) - caller_permission_keys
        end

        # The keys beyond the caller's own, ignoring an unbounded grantor: a
        # removal is answered by `caller_holds_super_role?` instead.
        def bounded_excess_keys(keys)
          Spree.permissions.expand_keys(keys) - caller_permission_keys
        end

        # What a role actually grants: a key its audience may no longer hold
        # grants nothing (see Spree::Ability), so it is nobody's to answer for.
        def role_grant_keys(role)
          Spree.permissions.expand_keys(role.permissions) & Spree.permissions.grantable_keys(role.audience)
        end

        def reject_super_role_grant!(roles)
          return false unless roles.any? { |role| super_role?(role) }
          return false if caller_holds_super_role?

          deny_role_grant!("You cannot grant the #{super_role_label} role.")
        end

        # A role is grantable when the caller holds every key it carries.
        def reject_privilege_escalating_grant!(roles)
          escalating = roles.reject { |role| excess_permission_keys(role_grant_keys(role)).empty? }
          return false if escalating.empty?

          deny_role_grant!("You cannot grant roles beyond your own privileges: #{escalating.map(&:name).join(', ')}")
        end

        # Staff only: the seller branch has no role assignment outside its
        # team endpoints, which carry their own gate.
        def reject_without_role_management!
          false
        end

        # A role id the resource does not own. Staff answer as they always
        # have — nothing to grant — and the seller half refuses.
        def reject_unknown_role_grant!
          false
        end

        # Whether the caller is bounded by nothing when granting.
        def unbounded_grantor?
          false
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
