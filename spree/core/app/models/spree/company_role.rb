module Spree
  # What a company member may do on the storefront: a named list of permission
  # keys from the `company` audience of the permission catalog
  # (docs/plans/6.2-company-member-roles.md).
  #
  # Every company owns its roles and is seeded with two built-in ones, `admin`
  # and `buyer`, which read their keys from code: Admin holds every company key
  # the catalog offers, so a scope an extension registers reaches Admins with
  # no data change, and Buyer holds a fixed list. Any other role is custom and
  # holds the keys stored in +permissions+; open source never creates one, an
  # extension's role management does.
  #
  # Never a staff role: company roles are not Spree::Role rows, and customers
  # never hold Spree::RoleUser assignments.
  class CompanyRole < Spree.base_class
    has_prefix_id :crole

    ADMIN = 'admin'.freeze
    BUYER = 'buyer'.freeze
    BUILT_IN = [ADMIN, BUYER].freeze
    AUDIENCE = :company
    BUYER_PERMISSIONS = %w[read_company_profile read_company_addresses write_company_carts].freeze

    normalizes :name, with: ->(value) { value.to_s.squish.presence }

    belongs_to :company, class_name: 'Spree::Company', inverse_of: :roles
    has_many :memberships, class_name: 'Spree::CompanyMembership', foreign_key: :role_id,
                           inverse_of: :role, dependent: :restrict_with_error
    has_many :invitations, class_name: 'Spree::CompanyInvitation', foreign_key: :role_id,
                           inverse_of: :role, dependent: nil

    validates :name, presence: true, uniqueness: { scope: [:company_id, *spree_base_uniqueness_scope], case_sensitive: false }
    validate :permissions_must_be_company_keys, if: :permissions_changed?
    validate :built_in_is_immutable, on: :update

    # Prepended so it runs before the restrict on memberships.
    before_destroy :ensure_can_be_deleted, prepend: true

    # Rows written before the column held anything read as an empty list.
    def permissions
      super || []
    end

    def permissions=(value)
      super(Array(value).map(&:to_s).compact_blank.uniq)
    end

    # @return [Boolean] whether this is one of the two roles every company has
    def built_in?
      BUILT_IN.include?(saved_name)
    end

    # The keys the role is defined by, as the API shows them: the catalog's
    # whole company audience for Admin, the code-defined list for Buyer, the
    # stored list otherwise.
    #
    # @return [Array<String>]
    def permission_keys
      case saved_name
      when ADMIN then Spree.permissions.grantable_keys(AUDIENCE)
      when BUYER then BUYER_PERMISSIONS
      else permissions
      end
    end

    # What the role actually grants: expanded (write implies read) and bounded
    # by what the catalog offers the company audience today, so a key an
    # extension has since withdrawn grants nothing.
    #
    # @return [Array<String>]
    def granted_keys
      Spree.permissions.expand_keys(permission_keys) & Spree.permissions.grantable_keys(AUDIENCE)
    end

    # @return [Boolean]
    def can_be_deleted?
      # Any invitation, not only pending ones: `role_id` is required, so a
      # spent invitation must keep a role to point at.
      !built_in? && !memberships.exists? && !invitations.exists?
    end

    private

    # A built-in role keeps its meaning while a rename is being validated.
    def saved_name
      name_in_database || name
    end

    def permissions_must_be_company_keys
      ungrantable = permissions - Spree.permissions.grantable_keys(AUDIENCE)
      return if ungrantable.empty?

      errors.add(:permissions, :invalid, message: I18n.t('spree.company_role_permissions_invalid', keys: ungrantable.join(', ')))
    end

    def built_in_is_immutable
      return unless BUILT_IN.include?(name_in_database)
      return unless will_save_change_to_name? || will_save_change_to_permissions?

      errors.add(:base, :immutable, message: I18n.t('spree.company_role_immutable'))
    end

    def ensure_can_be_deleted
      return if can_be_deleted?

      errors.add(:base, :cannot_be_deleted, message: I18n.t('spree.company_role_cannot_be_deleted'))
      throw(:abort)
    end
  end
end
