module Spree
  # Included into whatever a role can govern — a Store today, a marketplace
  # seller later. Assignments hang off the resource's own roles, so a user is
  # "in" a resource exactly when they hold one of its roles.
  module UserManagement
    extend ActiveSupport::Concern

    included do
      has_many :roles, class_name: 'Spree::Role', as: :resource, dependent: :destroy
      has_many :role_users, through: :roles, source: :role_users
      has_many :users, through: :role_users, source: :user, source_type: Spree.admin_user_class.to_s
      has_many :invitations, class_name: 'Spree::Invitation', as: :resource, dependent: :destroy
    end

    # Adds a user to the resource with the default user role
    # If no role is provided, the default user role will be used
    # If a role is provided, it will be used instead of the default user role
    #
    # The role must be one this resource owns: a role names what it governs, so
    # granting another's here would add the user somewhere else entirely.
    #
    # @param user [Spree.admin_user_class] The user to add to the resource
    # @param role [Spree::Role] The role to add the user to
    # @raise [ArgumentError] if the role belongs to another resource
    # @return [Spree::RoleUser]
    def add_user(user, role = nil)
      role ||= default_user_role
      raise ArgumentError, "#{role.name} does not belong to this #{self.class.name}" unless role.resource == self

      role.role_users.find_or_create_by!(user: user)
    end

    # Revokes a user's access to the resource, including any invitation still
    # pending for them here, so they cannot rejoin by accepting it.
    # @param user [Spree.admin_user_class] The user to remove from the resource
    # @return [void]
    def remove_user(user)
      # Invitations first: an acceptance locks its invitation row, so this
      # waits for one in flight and then removes the role it granted.
      transaction do
        revoke_pending_invitations_for(user)
        # One DELETE, evaluated against the latest committed rows. A per-row
        # destroy first SELECTs from MySQL's repeatable-read snapshot, which
        # misses a role an acceptance committed while this waited on its lock.
        Spree::RoleUser.where(user: user, role: roles).delete_all
      end
    end

    # Pending invitations addressed to this user, matched by invitee and,
    # case-insensitively, by email: an invitation sent before the account
    # existed carries only the address. Removing the user withdraws them.
    #
    # @return [ActiveRecord::Relation<Spree::Invitation>]
    def pending_invitations_for(user)
      pending = invitations.pending
      matching = pending.where(invitee: user)
      return matching if user.email.blank?

      matching.or(pending.where("LOWER(#{Spree::Invitation.table_name}.email) = LOWER(?)", user.email))
    end

    # Replaces the roles a member holds here, and revokes their other pending
    # invitations here so an older one cannot give back what was taken.
    #
    # @param user [Spree.admin_user_class] a member of this resource
    # @param new_roles [Array<Spree::Role>] roles this resource owns
    # @raise [ArgumentError] if a role belongs to another resource
    # @raise [ActiveRecord::RecordNotFound] if a role was deleted meanwhile
    # @return [void]
    def replace_user_roles(user, new_roles)
      foreign = new_roles.reject { |role| role.resource == self }
      raise ArgumentError, "#{foreign.map(&:name).join(', ')} does not belong to this #{self.class.name}" if foreign.any?

      transaction do
        # Deleting a seller role locks its rows before checking they are unused.
        locked = Spree::Role.where(id: new_roles.map(&:id)).lock.pluck(:id)
        raise ActiveRecord::RecordNotFound, 'Role not found' if locked.size < new_roles.map(&:id).uniq.size

        revoke_pending_invitations_for(user)
        Spree::RoleUser.where(user: user, role: roles).where.not(role: new_roles).delete_all
        new_roles.each { |role| role.role_users.find_or_create_by!(user: user) }
      end
    end

    # this can be overridden in the base model to use a different user role, eg. 'seller'
    def default_user_role
      Spree::Role.default_admin_role(self)
    end

    private

    def revoke_pending_invitations_for(user)
      # A locking read sees invitations committed after this transaction began,
      # which MySQL's repeatable-read snapshot would otherwise hide.
      pending_invitations_for(user).lock.destroy_all
    end
  end
end
