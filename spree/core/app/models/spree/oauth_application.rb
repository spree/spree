module Spree
  # An OAuth client: an MCP client today, a marketplace app or a
  # merchant-approved integration later. A merchant registers one, or the
  # client names the https address of its own metadata document as its client
  # id and Doorkeeper writes the row the first time it is used. There is no
  # dynamic registration: RFC 7591 is deprecated.
  #
  # A registered client belongs to the store that registered it. One read from
  # its document belongs to no store: its address means the same client to
  # everyone, so the store is recorded on each grant and token instead.
  class OauthApplication < Spree.base_class
    include ::Doorkeeper::Orm::ActiveRecord::Mixins::Application

    belongs_to :store, class_name: 'Spree::Store', optional: true
    before_validation -> { self.store ||= Spree::Current.store }, unless: :from_document?
    validates :store, presence: true, unless: :from_document?
    validate :store_is_not_changed, on: :update

    # Recognised by its marker rather than by having no store: a client read
    # before this rule still names the store that opened it first.
    scope :for_store, ->(store) { where(store_id: store.id).or(where.not(client_id_metadata_materialized_at: nil)) }

    self.table_name = 'spree_oauth_applications'

    has_prefix_id :oauthapp

    has_many :access_grants,
             class_name: 'Spree::OauthAccessGrant',
             foreign_key: :application_id,
             dependent: :destroy
    has_many :access_tokens,
             class_name: 'Spree::OauthAccessToken',
             foreign_key: :application_id,
             dependent: :destroy

    # Clients a merchant registered, without those read from a metadata document.
    scope :registered, -> { where(client_id_metadata_materialized_at: nil) }

    # What the back office lists: every registered client, and a client read
    # from its metadata document once a staff member connected it to this
    # store, so that access can be seen and revoked.
    scope :registered_or_connected, lambda { |store|
      registered.or(where(id: Spree::OauthAccessToken.live_for_staff.for_store(store).where.not(application_id: nil).select(:application_id)))
    }

    self.whitelisted_ransackable_scopes = %w[registered]

    # Clients read from a metadata document that nobody ever approved. Opening
    # the consent screen is enough to write such a row.
    scope :never_approved, lambda {
      where.not(client_id_metadata_materialized_at: nil).
        where.not(id: Spree::OauthAccessGrant.select(:application_id)).
        where.not(id: Spree::OauthAccessToken.where.not(application_id: nil).select(:application_id))
    }

    # Staff members' tokens for the current store that can still produce access.
    #
    # Not simply `not_expired`: an access token lasts hours while the refresh
    # token beside it lasts far longer, so a client whose access has lapsed
    # can mint another at will. Listing only unexpired access would hide a
    # connection from the screen that exists to revoke it — the one place a
    # merchant can actually stop it.
    has_many :live_access_tokens,
             -> { live_for_staff.for_store(Spree::Current.store) },
             class_name: 'Spree::OauthAccessToken',
             foreign_key: :application_id,
             inverse_of: :application,
             dependent: nil

    # Whether the client is known only from its own metadata document.
    #
    # @return [Boolean]
    def from_document?
      client_id_metadata_materialized_at.present?
    end

    # The scopes this client may ask for, blank when it is not limited. A
    # write permission implies the matching read one, and consent grants both,
    # so a client limited to `write_products` may be given `read_products` too.
    #
    # @return [Doorkeeper::OAuth::Scopes]
    def scopes
      super + Spree.permissions.expand_keys(super.to_a)
    end

    # Whether any staff member's access through this client is still live.
    #
    # The screen lists every registered client, so a row with no live token
    # may be one nobody has connected yet or one whose access was revoked —
    # and an empty permission list reads the same either way. A merchant
    # pressing Revoke has to see that it worked.
    #
    # @return [Boolean]
    def connected?
      live_access_tokens.any?
    end

    # What this application may currently do, as permission keys.
    #
    # Read from the tokens rather than the registration: a client is
    # registered once and granted per consent, so the registration's own
    # `scopes` column stays empty.
    #
    # @return [Array<String>]
    def live_token_scopes
      live_access_tokens.flat_map { |token| token.scopes.to_a }.uniq.sort
    end

    # When this application last obtained a token that still works.
    #
    # Not the last call it made: a token is minted once and then used for
    # hours, and nothing records a call. Reporting this as "last used" would
    # let a merchant read an actively running agent as idle, which is the
    # opposite of what the connected-apps screen is for.
    #
    # @return [ActiveSupport::TimeWithZone, nil]
    def last_authorized_at
      live_access_tokens.map(&:created_at).max
    end

    # Who approved this application's access, and when.
    #
    # Read from the oldest live token, because that is the consent still in
    # force — a later token refreshes an existing grant rather than replacing
    # who gave it. On the screen that decides whether to revoke, "Claude can
    # read your orders" is only half the story without the person who allowed
    # it.
    #
    # @return [Object, nil] a {Spree.admin_user_class} record
    def authorized_by
      oldest_live_token&.resource_owner
    end

    # @return [ActiveSupport::TimeWithZone, nil]
    def authorized_at
      oldest_live_token&.created_at
    end

    private

    def store_is_not_changed
      return if !store_id_changed? || store_id_was.nil?

      errors.add(:store, :store_association_can_not_be_changed, message: I18n.t('spree.errors.messages.store_association_can_not_be_changed'))
    end

    def oldest_live_token
      live_access_tokens.min_by(&:created_at)
    end
  end
end
