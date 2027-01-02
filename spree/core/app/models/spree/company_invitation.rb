module Spree
  # An email invited into a company that matches no store customer yet.
  # Memberships stay always-active and customer-backed, so the pending state
  # lives here (mirroring the staff invitation shape): acceptance registers
  # the customer through the customer-creation workflow — or binds an
  # already-authenticated one — and lands as a {Spree::CompanyMembership}.
  #
  # The token is plaintext, like the staff invitation and setup tokens. A
  # pending invitation carries the company role the membership will hold,
  # Buyer unless another is given (docs/plans/6.2-company-member-roles.md).
  class CompanyInvitation < Spree.base_class
    has_prefix_id :cinv

    include Spree::Metadata
    include Spree::CompanyRoleHolder

    publishes_lifecycle_events
    publishes_events :accepted, :revoked

    EXPIRY = 30.days

    has_secure_token :token

    belongs_to :company, class_name: 'Spree::Company', inverse_of: :invitations
    # nil when staff invites from the dashboard.
    belongs_to :inviter, class_name: Spree.customer_class.to_s, optional: true
    # Bound at acceptance.
    belongs_to :customer, class_name: Spree.customer_class.to_s, optional: true
    belongs_to :role, class_name: 'Spree::CompanyRole', inverse_of: :invitations

    normalizes :email, with: ->(email) { email.strip.downcase }

    validates :email, presence: true, email: true
    validates :email, uniqueness: { scope: :company_id, conditions: -> { pending } }
    validate :email_not_already_a_member, on: :create
    after_initialize :set_default_expiry, if: :new_record?

    # Re-inviting after expiry or revocation is allowed, which is why expired
    # rows fall out of +pending+ rather than merely being unusable.
    scope :pending, -> { where(accepted_at: nil, revoked_at: nil).where(arel_table[:expires_at].gt(Time.current)) }

    delegate :store, :store_id, to: :company

    self.whitelisted_ransackable_attributes = %w[email]

    # Derived, not a column: expiry is a date fact, acceptance and revocation
    # are stamps.
    #
    # @return [String]
    def status
      if accepted? then 'accepted'
      elsif revoked? then 'revoked'
      elsif expired? then 'expired'
      else 'pending'
      end
    end

    # @return [Boolean]
    def pending?
      accepted_at.nil? && revoked_at.nil? && !expired?
    end

    # @return [Boolean]
    def accepted?
      accepted_at.present?
    end

    # @return [Boolean]
    def revoked?
      revoked_at.present?
    end

    # @return [Boolean]
    def expired?
      expires_at < Time.current
    end

    # Withdraws a pending invitation; its token can then no longer be accepted.
    #
    # @return [Boolean]
    def revoke!
      # Locked, so an acceptance under way either finishes first or sees it.
      revoked = with_lock { pending? && update!(revoked_at: Time.current) }
      return false unless revoked

      publish_event('company_invitation.revoked')
      true
    end

    private

    def email_not_already_a_member
      return if company.nil? || company.customers.lookup_by_email(email).nil?

      errors.add(:email, :taken, message: I18n.t('spree.company_member_already_member'))
    end

    def set_default_expiry
      self.expires_at ||= EXPIRY.from_now
    end
  end
end
