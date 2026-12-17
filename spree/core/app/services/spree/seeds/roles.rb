module Spree
  module Seeds
    # A role belongs to what it governs, so every store gets its own
    # immutable admin. Seller roles are added only to a store with none: the
    # Owner role cannot be deleted, so a store that deleted every starter
    # role does not get them back on the next deploy.
    class Roles
      prepend Spree::ServiceModule::Base
      include StoreScoped

      private

      def seed(store)
        admin = Spree::Role.default_admin_role(store)
        admin.update_column(:mutable, false) if admin.read_attribute(:mutable)

        # One transaction, so a run stopped halfway is retried in full.
        store.with_lock do
          next if store.seller_roles.exists?

          Spree::SellerRole.owner_for(store)
          Spree::SellerRole.add_starter_roles(store)
        end
      end
    end
  end
end
