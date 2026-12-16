module Spree
  module Api
    module V3
      module Seller
        # The seller half of Spree::Api::V3::RoleGrantGuard, for inviting,
        # resending an invitation, reading its acceptance link, withdrawing it
        # and removing a member.
        #
        # The caller holds what their roles on this seller grant, read from
        # their ability: the Seller API accepts no secret key and no OAuth
        # token. Granting is bounded by those keys for everyone, owners
        # included. Only an owner grants the owner role or acts on an owner,
        # and an owner may take anything away. A role this seller does not own
        # is refused rather than ignored.
        module RoleGrantGuard
          extend ActiveSupport::Concern
          include Spree::Api::V3::RoleGrantGuard

          included do
            # The key gate leaves a custom ability without catalog keys to
            # CanCanCan, and a team list authorizes no record, so every action
            # checks the team permission here too.
            before_action :require_team_permission!
          end

          private

          def require_team_permission!
            render_missing_permission(required_team_key) unless caller_permission_keys.include?(required_team_key)
          end

          def required_team_key
            "#{action_kind}_#{scoped_resource_name}"
          end

          # Runs a team change under a lock on the seller, judging the caller
          # by what they hold once the lock is taken: `current_ability` is
          # built once per request, so it would miss a demotion that landed
          # while this request waited — including one that took the team
          # permission itself away.
          def with_team_lock
            current_seller.with_lock do
              %i[@current_ability @staff_permission_keys @caller_permission_keys @caller_roles].each do |memo|
                remove_instance_variable(memo) if instance_variable_defined?(memo)
              end
              next render_missing_permission(required_team_key) unless caller_permission_keys.include?(required_team_key)

              yield
            end
          end

          def role_grant_resource
            current_seller
          end

          def super_role?(role)
            role.owner?
          end

          def super_role_label
            'owner'
          end

          def caller_holds_super_role?
            caller_roles.any?(&:owner?)
          end

          # Owners grant within their own keys too: the owner role can be narrowed.
          def unbounded_grantor?
            false
          end

          # The keys the key gate reads. A custom ability without catalog keys
          # is answered from the caller's roles instead.
          def caller_permission_keys
            @caller_permission_keys ||=
              if current_ability.respond_to?(:permission_keys)
                staff_permission_keys
              else
                caller_roles.flat_map(&:granted_keys).uniq
              end
          end

          # @return [Array<Spree::Role>]
          def caller_roles
            return @caller_roles if defined?(@caller_roles)

            @caller_roles = current_user.spree_roles.for_resource(current_seller).to_a
          end

          def reject_unknown_role_grant!
            deny_role_grant!('You cannot grant a role this seller does not have.')
          end
        end
      end
    end
  end
end
