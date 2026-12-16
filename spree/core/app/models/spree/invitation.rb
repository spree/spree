module Spree
  class Invitation < Spree.base_class
    publishes_events :accepted, :created, :resent

    has_prefix_id :inv

    # How long an invitation link works, from the email that carries it.
    VALID_FOR = 2.weeks
    # However often it is resent, an invitation stops working this long after
    # it was first sent.
    MAX_LIFETIME = 30.days

    has_secure_token
    acts_as_paranoid

    #
    # Virtual Attributes
    #
    attribute :skip_email, :boolean, default: false

    #
    # Associations
    #
    belongs_to :resource, polymorphic: true # eg. Store, Seller, Account
    belongs_to :inviter, polymorphic: true # User or AdminUser
    belongs_to :invitee, polymorphic: true, optional: true # User or AdminUser
    belongs_to :role, class_name: 'Spree::Role'
    has_one :role_user, dependent: :nullify, class_name: 'Spree::RoleUser', inverse_of: :invitation

    #
    # Validations
    #
    validates :email, email: true, presence: true
    validates :token, presence: true, uniqueness: true
    validates :inviter, :resource, presence: true
    validate :invitee_is_not_inviter, on: :create
    validate :invitee_already_exists, on: :create
    validate :role_belongs_to_resource

    #
    # Scopes
    #
    scope :not_expired, -> { where('expires_at > ?', Time.current) }

    #
    # Status
    #
    # No state machine — acceptance runs through Spree::Invitations::Accept
    # (docs/plans/6.0-service-workflows.md), which checks the expiry window
    # and the invitee before it writes. Those were state-scoped validations
    # on the machine's `accepted` state; as workflow guards they refuse the
    # acceptance outright instead of leaving a record that fails to save.
    include Spree::HasStatus
    has_status :pending, :accepted, default: :pending

    #
    # Callbacks
    #
    after_initialize :set_defaults, if: :new_record?
    before_validation :set_resource, if: :new_record?
    before_validation :set_invitee_from_email, on: :create
    # Waits for a seller role definition being deleted, which locks its
    # linked rows, and then fails on the missing role instead of offering it.
    before_create :lock_role
    after_commit :publish_invitation_created_event, on: :create, unless: :skip_email

    # returns the store for the invitation
    # if the resource is a store, return the resource
    # if the resource responds to store, return the store
    # otherwise, return the current store
    # @return [Spree::Store]
    def store
      if resource.is_a?(Spree::Store)
        resource
      elsif resource.respond_to?(:store)
        resource.store
      else
        Spree::Store.current
      end
    end

    # returns true if the invitation has expired. An invitation saved without
    # an expiry (older rows) expires VALID_FOR after it was created, so it can
    # never be accepted forever.
    # @return [Boolean]
    def expired?
      deadline = expires_at || created_at&.+(VALID_FOR)
      deadline.present? && deadline < Time.current
    end

    # @deprecated Call Spree.invitation_accept_workflow — removed in 6.3.
    def accept
      Spree::Deprecation.warn(
        'Spree::Invitation#accept is deprecated and will be removed in Spree 6.3. Call Spree.invitation_accept_workflow instead.'
      )
      Spree.invitation_accept_workflow.call(invitation: self).success?
    end

    # @deprecated Call Spree.invitation_accept_workflow — removed in 6.3.
    def accept!
      Spree::Deprecation.warn(
        'Spree::Invitation#accept! is deprecated and will be removed in Spree 6.3. Call Spree.invitation_accept_workflow instead.'
      )
      result = Spree.invitation_accept_workflow.call(invitation: self)

      if result.failure?
        # ResultError#to_s unwraps an ActiveModel::Errors into its full
        # messages; its `value` would inspect the object into the message.
        errors.add(:base, result.error.to_s)
        raise ActiveRecord::RecordInvalid, self
      end

      true
    end

    # The link that accepts this invitation. It carries the token, which is the
    # only credential acceptance asks for, so hand it only to a caller who could
    # have sent the invitation themselves.
    #
    # @return [String] an absolute URL when the app's origin is configured, otherwise a path
    def acceptance_url
      Rails.application.routes.url_helpers.admin_invitation_acceptance_url(self)
    end

    # Why the last #resend! refused: :expired, :already_accepted or :revoked.
    # Nil when it sent the email, or when the record failed validation, in
    # which case `errors` says why.
    attr_reader :resend_refusal

    # Resends the invitation email if the invitation is pending and not expired.
    # The token is rotated first, so a link that leaked with the earlier email
    # stops working, and the invitee gets the full window again from the new
    # email rather than whatever was left of the old one, up to MAX_LIFETIME
    # after the invitation was created. The row is locked and re-read first,
    # so a resend racing an acceptance or a revoke is refused, not reported as
    # sent.
    #
    # @return [Boolean] true when the email went out again, false when refused
    def resend!
      sent = with_lock do
        @resend_refusal = resend_refusal_reason
        next false if @resend_refusal

        self.expires_at = [VALID_FOR.from_now, lifetime_ends_at].min
        regenerate_token # saves the new expiry along with the token
        true
      rescue ActiveRecord::RecordInvalid
        restore_attributes
        false
      end

      # After the outermost commit, or the email job could read the token
      # this replaced when a caller resends inside its own transaction.
      ActiveRecord.after_all_transactions_commit { publish_event('invitation.resent') } if sent
      sent
    end

    # The staff account holding the invited address, if one exists. Matched
    # the way the account's email uniqueness is, case-insensitively, so an
    # address typed in another case still finds the one account it can belong
    # to. Resolved by record rather than by comparing strings in Ruby, whose
    # case folding is wider than the database's. Failing that, an exact match
    # through the model, so an app that encrypts email still finds the account.
    def invitee_account
      return if email.blank?

      Spree.admin_user_class.where('LOWER(email) = LOWER(?)', email).first ||
        Spree.admin_user_class.find_by(email: email)
    end

    private

    def lock_role
      return if Spree::Role.where(id: role_id).lock.exists?

      errors.add(:role, :blank)
      throw :abort
    end

    def publish_invitation_created_event
      publish_event('invitation.created')
    end

    # This method is kept for backwards compatibility.
    # Email sending is now handled by the InvitationEmailSubscriber via the 'invitation.accept' event.
    def send_acceptance_notification
      # no-op - email is sent via event subscriber
    end

    def set_defaults
      self.expires_at ||= VALID_FOR.from_now
    end

    def resend_refusal_reason
      if deleted?
        :revoked
      elsif accepted?
        :already_accepted
      elsif expired? || lifetime_ends_at <= Time.current
        :expired
      end
    end

    def lifetime_ends_at
      created_at + MAX_LIFETIME
    end

    # A role names what it governs, so the invitation follows it — one carrying
    # another resource's role would grant access somewhere the inviter never
    # named. Resolved at validation rather than on initialize, since a caller's
    # own `resource` is not assigned yet when the record is instantiated. The
    # role is never defaulted: the inviter names it, and the controller checks
    # they may grant it.
    def set_resource
      self.resource ||= role&.resource || Spree::Store.current
    end

    def invitee_is_not_inviter
      if invitee == inviter
        errors.add(:invitee, :same_as_inviter, message: I18n.t('spree.errors.messages.same_as_inviter'))
      end
    end

    # Accepting the invitation grants the role, which carries its own resource
    # — so a mismatch would hand out access to somewhere else entirely.
    def role_belongs_to_resource
      return if role.blank? || resource.blank?
      return if role.resource == resource

      errors.add(:role, :invitation_role_resource_mismatch, message: I18n.t('spree.invitation_role_resource_mismatch'))
    end

    def invitee_already_exists
      return if resource.blank?

      # Check role_users directly for better performance and to avoid potential source_type issues
      user_to_check = invitee || invitee_account
      return if user_to_check.blank?

      if resource.role_users.exists?(user: user_to_check)
        errors.add(:email, :already_a_member, message: I18n.t('spree.errors.messages.already_a_member'))
      end
    end

    def set_invitee_from_email
      return if invitee.present?

      self.invitee = invitee_account
    end
  end
end
