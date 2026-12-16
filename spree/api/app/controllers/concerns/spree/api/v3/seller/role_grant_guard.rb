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

          private

          # Runs a team change under a lock on the seller, judging the caller
          # by what they hold once the lock is taken: `current_ability` is
          # built once per request, so it would miss a demotion that landed
          # while this request waited — including one that took the team
          # permission itself away.
          def with_team_lock
            current_seller.with_lock do
              remove_instance_variable(:@caller_roles) if defined?(@caller_roles)
              @caller_permission_keys = permission_keys_of(Spree.ability_class.new(current_user, ability_options))
              next render_missing_permission('write_seller_team') unless caller_permission_keys.include?('write_seller_team')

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

          def caller_permission_keys
            @caller_permission_keys ||= permission_keys_of(current_ability)
          end

          # A custom ability without catalog keys is answered from the
          # caller's roles, bounded as Spree::Ability bounds them.
          def permission_keys_of(ability)
            return ability.permission_keys.map(&:to_s) if ability.respond_to?(:permission_keys)

            caller_roles.flat_map { |role| role_grant_keys(role) }.uniq
          end

          # @return [Array<Spree::Role>]
          def caller_roles
            return @caller_roles if defined?(@caller_roles)

            @caller_roles = current_user.spree_roles.for_resource(current_seller).to_a
          end

          def reject_unknown_role_grant!
            deny_role_grant!('You cannot grant a role this seller does not have.')
          end

          def last_super_role_holder?(user)
            owner_roles = current_seller.roles.select(&:owner?)
            Spree::RoleUser.where(role: owner_roles).where.not(user: user).none?
          end

          def last_super_role_message
            'The seller must keep at least one owner.'
          end
        end
      end
    end
  end
end
