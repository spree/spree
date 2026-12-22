module Spree
  module MaintenanceTasks
    module Upgrade
      # Lists staff assignments that hold no role. The roles migration
      # (AddResourceToSpreeRoles) used to leave one for each staff member of
      # every store or seller after the first that a role was held on, and the
      # columns that named that store are gone, so the merchant re-invites
      # them. Deletes nothing.
      class StaffWithoutRole < Spree::MaintenanceTask
        def collection
          Spree::RoleUser.where(role_id: nil).order(:id)
        end

        def process(role_user)
          email = role_user.user.try(:email) || "#{role_user.user_type} #{role_user.user_id}, since deleted"
          report("#{email} holds no role. Invite them again to the store or seller they work for.")
          tally(:without_role)
        end

        private

        # The CLI runs a task inline, so each line reaches the operator there.
        def report(line)
          if run&.initiated_via == 'cli'
            $stdout.puts(line)
          else
            Rails.logger.info("[staff_without_role] #{line}")
          end
        end
      end
    end
  end
end
