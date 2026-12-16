module Spree
  module MaintenanceTasks
    module Upgrade
      # 6.1 → 6.2: gives every store the starter seller roles — Manager,
      # Catalog, Orders and Finance — skipping any name already in use
      # (docs/plans/6.2-seller-permissions.md). Safe to run again.
      class AddSellerStarterRoles < Spree::MaintenanceTask
        supports_dry_run

        def collection
          Spree::Store.order(:id)
        end

        # @param store [Spree::Store]
        # @return [void]
        def process(store)
          if dry_run?
            taken = store.seller_roles.pluck(:name).map(&:downcase)
            missing = Spree::SellerRole::STARTER_ROLES.keys.count { |name| taken.exclude?(name.downcase) }
            return tally(:would_add_role, missing) if missing.positive?

            return
          end

          added = Spree::SellerRole.add_starter_roles(store)
          tally(:role_added, added.size) if added.any?
        end
      end
    end
  end
end
