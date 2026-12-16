module Spree
  # A role the marketplace defines for its sellers' teams
  # (docs/plans/6.2-seller-permissions.md).
  #
  # Staff define it once; each seller holds its own `Spree::Role` linked to it,
  # which reads its name, description and permissions through the link. An
  # assignment still points at a role owned by one seller, so one seller's team
  # never reaches another's data or the store's back office.
  #
  # The Owner definition is the one every seller's owner holds. It cannot be
  # deleted, and its row per seller is the seller's `admin` role, created on
  # first use rather than fanned out.
  class SellerRole < Spree.base_class
    has_prefix_id :srole

    include Spree::SingleStoreResource

    OWNER_NAME = 'Owner'.freeze
    # Without these nobody could run onboarding or ever add another owner.
    OWNER_REQUIRED_PERMISSIONS = %w[write_seller_profile write_seller_team].freeze
    LINK_BATCH_SIZE = 500
    # The roles a new marketplace starts with. Each also reads the dashboard.
    STARTER_ROLES = {
      'Manager' => {
        description: 'Runs the shop day to day: orders, catalog, shipping, profile and team.',
        permissions: %w[write_orders write_fulfillments write_products read_product_types write_media write_stock
                        write_delivery_methods write_package_types write_seller_profile write_seller_team]
      },
      'Catalog' => {
        description: 'Lists products and keeps stock up to date.',
        permissions: %w[write_products read_product_types write_media write_stock read_package_types]
      },
      'Orders' => {
        description: 'Packs and ships orders.',
        permissions: %w[write_orders write_fulfillments read_products read_stock read_package_types]
      },
      'Finance' => {
        description: 'Reads orders and earnings.',
        permissions: %w[read_orders read_seller_earnings]
      }
    }.freeze

    normalizes :name, with: ->(value) { value.to_s.squish.presence }

    attribute :permissions, default: -> { [] }
    attr_readonly :owner

    #
    # Associations
    #
    # Removed by the guard in `destroy_linked_roles`, which first makes sure
    # nobody holds them.
    has_many :roles, class_name: 'Spree::Role', dependent: nil, inverse_of: :seller_role

    #
    # Validations
    #
    validates :name, presence: true,
                     uniqueness: { scope: [*spree_base_uniqueness_scope, :store_id], case_sensitive: false, allow_blank: true }
    validate :name_is_not_reserved
    validate :permissions_must_be_grantable_to_sellers, if: :permissions_changed?
    validate :all_permissions_only_on_owner, if: :all_permissions?
    validate :owner_keeps_required_permissions, if: :owner?

    #
    # Callbacks
    #
    before_create :lock_store
    after_create :link_existing_sellers, unless: :owner?
    before_destroy :destroy_linked_roles, prepend: true

    # The store's Owner definition, created on first use.
    #
    # @param store [Spree::Store]
    # @return [Spree::SellerRole]
    def self.owner_for(store)
      store.seller_roles.find_by(owner: true) || create_owner_for(store)
    end

    def self.create_owner_for(store)
      store.with_lock do
        # A locking read: MySQL's snapshot from before the lock would miss an
        # Owner created while this waited.
        store.seller_roles.lock.find_by(owner: true) ||
          store.seller_roles.create!(owner: true, all_permissions: true, name: free_owner_name(store))
      end
    end
    private_class_method :create_owner_for

    # "Owner", unless staff already gave that name to another role.
    def self.free_owner_name(store)
      taken = taken_names(store)
      return OWNER_NAME if taken.exclude?(OWNER_NAME.downcase)

      (2..).lazy.map { |number| "#{OWNER_NAME} #{number}" }.find { |name| taken.exclude?(name.downcase) }
    end
    private_class_method :free_owner_name

    # Adds the starter roles, skipping any name the store already uses.
    #
    # @param store [Spree::Store]
    # @return [Array<Spree::SellerRole>] the roles created
    def self.add_starter_roles(store)
      missing_starter_roles(store).map do |name, attributes|
        store.seller_roles.create!(name: name, **attributes)
      end
    end

    # The starter roles a store lacks by name, with the permissions this app
    # still offers sellers: an app may have unregistered a scope one uses.
    #
    # @param store [Spree::Store]
    # @return [Hash{String => Hash}] name => description and permissions
    def self.missing_starter_roles(store)
      taken = taken_names(store)
      grantable = Spree.permissions.grantable_keys(:seller)

      STARTER_ROLES.each_with_object({}) do |(name, attributes), missing|
        permissions = attributes[:permissions] & grantable
        next if taken.include?(name.downcase) || permissions.empty?

        missing[name] = { description: attributes[:description],
                          permissions: (['read_dashboard'] & grantable) + permissions }
      end
    end

    def self.taken_names(store)
      store.seller_roles.pluck(:name).map(&:downcase)
    end
    private_class_method :taken_names

    # A definition and a seller created together must each see the other.
    # Both lock the store row first, so one waits for the other to commit.
    #
    # @param store_id [Integer]
    # @return [void]
    def self.lock_store(store_id)
      Spree::Store.where(id: store_id).lock.pick(:id)
    end

    # Inserts a new seller's row for every definition but the Owner one, whose
    # row is created on first use by `Role.default_admin_role`.
    #
    # @param seller [Spree::Seller]
    # @return [void]
    def self.link_new_seller(seller)
      rows = seller.store.seller_roles.where(owner: false).lock.map { |definition| definition.linked_role_attributes(seller.id) }
      Spree::Role.insert_all(rows, unique_by: insert_unique_by) if rows.any?
    end

    # PostgreSQL and SQLite need the index to skip on; MySQL skips on any.
    def self.insert_unique_by
      Spree::Role.connection.adapter_name.match?(/mysql|trilogy/i) ? nil : :index_spree_roles_on_resource_and_name
    end

    def permissions
      super || []
    end

    def permissions=(value)
      super(Array(value).map(&:to_s).compact_blank.uniq)
    end

    # What a linked role grants. With `all_permissions` this follows the
    # catalog, so a permission later opened to sellers reaches owners.
    #
    # @return [Array<String>]
    def effective_permissions
      all_permissions? ? Spree.permissions.grantable_keys(:seller) : permissions
    end

    # The keys the role editor shows: a key the catalog no longer offers is
    # left out, so saving the form cannot fail on one the picker cannot show.
    #
    # @return [Array<String>]
    def displayed_permissions
      effective_permissions & Spree.permissions.grantable_keys(:seller)
    end

    # Sellers whose role for this definition is not linked to it. For the
    # Owner definition, owners from before 6.2 and owners narrowed by hand;
    # for any other, sellers that miss their row.
    #
    # @return [ActiveRecord::Relation<Spree::Seller>]
    def unlinked_sellers
      if owner?
        store.sellers.where(id: Spree::Role.seller_owner_rows.where(seller_role_id: nil).select(:resource_id))
      else
        store.sellers.where.not(id: roles.select(:resource_id))
      end
    end

    # An unlinked seller and what linking would give its role.
    UnlinkedSeller = Data.define(:seller, :gained_permissions)

    # What linking would give each unlinked seller's role.
    #
    # @return [Array<UnlinkedSeller>] in seller name order
    def unlinked_seller_changes
      sellers = unlinked_sellers.order(:name).to_a
      granted = owner_rows_for(sellers).to_h { |role| [role.resource_id, role.granted_keys] }

      sellers.map do |seller|
        UnlinkedSeller.new(seller: seller, gained_permissions: displayed_permissions - granted.fetch(seller.id, []))
      end
    end

    # Links every unlinked seller. For the Owner definition this hands a
    # narrowed owner back what was taken away, which is why staff confirm it.
    #
    # @return [Integer] how many sellers were linked
    def link_sellers!
      store.with_lock do
        # Re-read under the lock: a definition deleted while this waited
        # must not get rows again.
        lock!
        if owner?
          link_owner_rows!(Spree::Role.seller_owner_rows.where(resource_id: store.sellers.select(:id)))
        else
          insert_linked_roles(unlinked_sellers.lock.pluck(:id))
        end
      end
    end

    # Links the given owner rows that are not linked yet to this definition.
    #
    # @param rows [ActiveRecord::Relation<Spree::Role>] owner rows
    # @return [Integer] rows linked
    def link_owner_rows!(rows)
      rows.where(seller_role_id: nil).update_all(seller_role_id: id, mutable: false, updated_at: Time.current)
    end

    # The stored name of this definition's row on each seller. An owner's
    # row keeps `admin`; any other uses the definition's id, so renaming a
    # definition touches one row and a role a developer made cannot collide.
    #
    # @return [String]
    def linked_role_name
      owner? ? Spree::Role::ADMIN_ROLE : prefixed_id
    end

    # Inserts this definition's row on each of the given sellers, skipping
    # any that already exist.
    #
    # @param seller_ids [Array<Integer>]
    # @return [Integer] rows inserted
    def insert_linked_roles(seller_ids)
      seller_ids.each_slice(LINK_BATCH_SIZE).sum do |batch|
        # Counted, not read from the result: MySQL returns no inserted rows.
        before = roles.where(resource_id: batch).count
        Spree::Role.insert_all(
          batch.map { |seller_id| linked_role_attributes(seller_id) },
          unique_by: self.class.insert_unique_by
        )
        roles.where(resource_id: batch).count - before
      end
    end

    # @param seller_id [Integer]
    # @return [Hash] the row `insert_all` writes for this definition on a seller
    def linked_role_attributes(seller_id)
      # Stamped here, not by the database, so the rows follow the app's clock.
      now = Time.current
      {
        resource_type: Spree::Seller.to_s, resource_id: seller_id, seller_role_id: id,
        name: linked_role_name, mutable: false, permissions: [], created_at: now, updated_at: now
      }
    end

    private

    def owner_rows_for(sellers)
      return Spree::Role.none unless owner?

      Spree::Role.seller_owner_rows.where(resource_id: sellers.map(&:id))
    end

    def lock_store
      self.class.lock_store(store_id)
    end

    # One locking read: MySQL's repeatable-read snapshot, taken by the name
    # validation before the store lock, would hide a seller committed while
    # this waited on it.
    def link_existing_sellers
      insert_linked_roles(store.sellers.lock.pluck(:id))
    end

    # Sellers on whose row somebody still depends: a member, or an
    # invitation that can still be accepted. Locks the rows, so an
    # invitation created meanwhile waits and then fails on a missing role.
    # The invitations are locked before members are read: an acceptance
    # holding one commits its new member first, and is counted.
    def busy_sellers
      role_ids = roles.lock.pluck(:id)
      Spree::Invitation.where(role_id: role_ids).lock.pluck(:id)
      busy_role_ids = Spree::RoleUser.where(role_id: role_ids).lock.pluck(:role_id).uniq |
                      Spree::Invitation.pending.not_expired.where(role_id: role_ids).distinct.pluck(:role_id)
      return Spree::Seller.none if busy_role_ids.empty?

      Spree::Seller.where(id: Spree::Role.where(id: busy_role_ids).select(:resource_id)).order(:name)
    end

    def destroy_linked_roles
      return true if destroyed_by_association

      # Waits for a seller being created, whose row for this definition is
      # not visible yet and would otherwise outlive it.
      lock_store

      if owner?
        errors.add(:base, :seller_role_owner_cannot_be_deleted, message: I18n.t('spree.seller_role_owner_cannot_be_deleted'))
        throw :abort
      end

      busy = busy_sellers.pluck(:name)
      if busy.any?
        errors.add(:base, :seller_role_in_use, message: I18n.t('spree.seller_role_in_use', sellers: busy.to_sentence))
        throw :abort
      end

      # Linked rows are locked against deletion one by one; the definition
      # removes them all at once, with the invitations nobody can accept.
      role_ids = roles.ids
      Spree::Invitation.where(role_id: role_ids).delete_all
      Spree::Role.where(id: role_ids).delete_all
    end

    # Members of a role named "admin" would pass as their seller's owners.
    def name_is_not_reserved
      return unless name&.casecmp?(Spree::Role::ADMIN_ROLE)

      errors.add(:name, :seller_role_name_reserved, message: I18n.t('spree.seller_role_name_reserved'))
    end

    def permissions_must_be_grantable_to_sellers
      ungrantable = permissions - Spree.permissions.grantable_keys(:seller)
      return if ungrantable.none?

      errors.add(:permissions, :role_permissions_not_grantable_for_audience,
                 message: I18n.t('spree.role_permissions_not_grantable_for_audience', audience: :seller, keys: ungrantable.join(', ')))
    end

    def all_permissions_only_on_owner
      return if owner?

      errors.add(:all_permissions, :seller_role_all_permissions_owner_only, message: I18n.t('spree.seller_role_all_permissions_owner_only'))
    end

    def owner_keeps_required_permissions
      return if all_permissions?

      missing = (OWNER_REQUIRED_PERMISSIONS & Spree.permissions.grantable_keys(:seller)) - Spree.permissions.expand_keys(permissions)
      return if missing.none?

      errors.add(:permissions, :seller_role_owner_permissions_required,
                 message: I18n.t('spree.seller_role_owner_permissions_required', keys: missing.join(', ')))
    end
  end
end
