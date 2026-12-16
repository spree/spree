module Spree
  module MaintenanceTasks
    module Upgrade
      # 6.1 → 6.2: links every seller's owner role to the store's Owner role
      # definition, so editing that definition reaches every owner
      # (docs/plans/6.2-seller-permissions.md).
      #
      # An owner role missing a permission that 6.0 gave every owner, and that
      # the catalog still offers, was narrowed by hand. It is left unlinked and
      # counted, so nobody regains access that was taken away; staff see those
      # sellers in the Owner role's editor and can link them from there.
      #
      # Linked rows keep their stored permissions, so a rollback still works.
      # Also adds any row a seller is missing for another definition. Safe to
      # run again.
      class LinkSellerOwnerRoles < Spree::MaintenanceTask
        supports_dry_run

        # Keys 6.2 opened to sellers. An owner from 6.1 never held them, so
        # their absence does not mean the role was narrowed.
        ADDED_IN_6_2 = %w[read_seller_team write_seller_team].freeze

        def collection
          Spree::Store.where(id: Spree::Seller.select(:store_id)).order(:id)
        end

        # @param store [Spree::Store]
        # @return [void]
        def process(store)
          owner = dry_run? ? store.seller_roles.find_by(owner: true) : Spree::SellerRole.owner_for(store)

          link_owner_roles(store, owner)
          add_missing_rows(store)
        end

        private

        def link_owner_roles(store, owner)
          expected = expected_owner_keys(store)
          unlinked_owner_roles(store).find_in_batches do |roles|
            linkable, narrowed = roles.partition { |role| (expected - role.stored_permission_keys).empty? }
            tally(dry_run? ? :would_leave_narrowed_owner_unlinked : :narrowed_owner_left_unlinked, narrowed.size) if narrowed.any?
            next if linkable.empty?
            next tally(:would_link_owner_role, linkable.size) if dry_run?

            owner.link_owner_rows!(Spree::Role.where(id: linkable.map(&:id)))
            tally(:owner_role_linked, linkable.size)
          end
        end

        def add_missing_rows(store)
          store.seller_roles.where(owner: false).find_each do |definition|
            if dry_run?
              missing = definition.unlinked_sellers.count
              tally(:would_add_linked_role, missing) if missing.positive?
            else
              added = definition.link_sellers!
              tally(:linked_role_added, added) if added.positive?
            end
          end
        end

        def unlinked_owner_roles(store)
          Spree::Role.seller_owner_rows.where(resource_id: store.sellers.select(:id), seller_role_id: nil)
        end

        # A key no owner of the store holds was opened to sellers after they
        # were created, by an extension or the app, not taken away by hand.
        def expected_owner_keys(store)
          held = Spree::Role.seller_owner_rows.where(resource_id: store.sellers.select(:id)).
                 find_each.reduce(Set.new) { |keys, role| keys.merge(role.stored_permission_keys) }

          (Spree.permissions.grantable_keys(:seller) - ADDED_IN_6_2) & held.to_a
        end
      end
    end
  end
end
