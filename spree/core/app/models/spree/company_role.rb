module Spree
  # What a company member may do on the storefront: a named list of permission
  # keys from the `company` audience of the permission catalog
  # (docs/plans/6.2-company-member-roles.md).
  #
  # Every company owns its roles and is seeded with two, `admin` and `buyer`,
  # whose keys are written into +permissions+ like any other role's. Those two
  # keep their names, which is how the company finds them. Open source never
  # creates or edits a role; an extension's role management does.
  #
  # Never a staff role: company roles are not Spree::Role rows, and customers
  # never hold Spree::RoleUser assignments.
  class CompanyRole < Spree.base_class
    has_prefix_id :crole

    ADMIN = 'admin'.freeze
    BUYER = 'buyer'.freeze
    SEEDED_NAMES = [ADMIN, BUYER].freeze
    AUDIENCE = :company
    # What a new company's Buyer role is seeded with. Its Admin role is
    # seeded with every company key the catalog offers.
    BUYER_PERMISSIONS = %w[read_company_profile read_company_addresses write_company_carts].freeze

    normalizes :name, with: ->(value) { value.to_s.squish.presence }

    belongs_to :company, class_name: 'Spree::Company', inverse_of: :roles
    has_many :memberships, class_name: 'Spree::CompanyMembership', foreign_key: :role_id,
                           inverse_of: :role, dependent: :restrict_with_error
    has_many :invitations, class_name: 'Spree::CompanyInvitation', foreign_key: :role_id,
                           inverse_of: :role, dependent: nil

    validates :name, presence: true, uniqueness: { scope: [:company_id, *spree_base_uniqueness_scope], case_sensitive: false }
    validate :permissions_must_be_company_keys, if: :permissions_changed?
    validate :seeded_name_cannot_change, on: :update, if: :name_changed?

    # Prepended so it runs before the restrict on memberships.
    before_destroy :ensure_can_be_deleted, prepend: true

    # Rows written before the column held anything read as an empty list.
    def permissions
      super || []
    end

    def permissions=(value)
      super(Array(value).map(&:to_s).compact_blank.uniq)
    end

    # What the role actually grants: expanded (write implies read) and bounded
    # by what the catalog offers the company audience today, so a key an
    # extension has since withdrawn grants nothing.
    #
    # @return [Array<String>]
    def granted_keys
      Spree.permissions.expand_keys(permissions) & Spree.permissions.grantable_keys(AUDIENCE)
    end

    # @return [Boolean]
    def can_be_deleted?
      # Any invitation, not only pending ones: `role_id` is required, so a
      # spent invitation must keep a role to point at.
      !memberships.exists? && !invitations.exists?
    end

    private

    def permissions_must_be_company_keys
      ungrantable = permissions - Spree.permissions.grantable_keys(AUDIENCE)
      return if ungrantable.empty?

      errors.add(:permissions, :invalid, message: I18n.t('spree.company_role_permissions_invalid', keys: ungrantable.join(', ')))
    end

    def seeded_name_cannot_change
      return unless SEEDED_NAMES.include?(name_in_database.downcase)

      errors.add(:name, :cannot_be_changed, message: I18n.t('spree.company_role_name_cannot_be_changed'))
    end

    # Asked without locks first: a member change locks the membership and then
    # its role, so locking a role in use the other way round could deadlock.
    def ensure_can_be_deleted
      return if can_be_deleted? && unheld_under_lock?

      errors.add(:base, :cannot_be_deleted, message: I18n.t('spree.company_role_cannot_be_deleted'))
      throw(:abort)
    end

    # The role is locked first, so a member or invitation being given it either
    # is counted here or finds it gone (Spree::CompanyRoleHolder). The holders
    # are read with a lock because a longer MySQL transaction would otherwise
    # miss those added since it began.
    def unheld_under_lock?
      self.class.lock.where(id: id).pick(:id)
      [memberships, invitations].none? { |holders| holders.lock.exists? }
    end
  end
end
