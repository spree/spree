module Spree
  class ApiKey < Spree.base_class
    has_prefix_id :key  # Spree-specific: api key

    include Spree::Actor
    include Spree::SingleStoreResource

    KEY_TYPES = %w[publishable secret].freeze
    PREFIXES = { 'publishable' => 'pk_', 'secret' => 'sk_' }.freeze
    TOKEN_LENGTH = 24

    # Convenience aliases expanded at check time (never stored expanded).
    ALIAS_SCOPES = %w[read_all write_all].freeze

    # Admin API authorization scopes — the permission catalog keys a store's
    # own back office may hold, plus the aliases. Derived from the catalog so
    # an extension registering a resource
    # (`Spree.permissions.register_scope`) makes its keys mintable on secret
    # keys with no further wiring. See docs/plans/6.0-admin-rbac.md.
    #
    # Staff-grantable only: a secret key is issued against a store, so keys
    # that exist for another audience (a seller's own profile or books) are
    # not mintable on one.
    #
    # @return [Array<String>]
    def self.known_scopes
      Spree.permissions.grantable_keys(Spree::PermissionConfiguration::STAFF_AUDIENCE) + ALIAS_SCOPES
    end

    # Scopes are stored in a JSON column (jsonb on PostgreSQL, json elsewhere).
    # The DB driver handles array <-> JSON conversion; no `serialize` needed.
    attribute :scopes, default: []

    def scopes=(value)
      super(Array(value).map(&:to_s).reject(&:blank?))
    end

    # Returns the raw token value. For publishable keys this is the persisted
    # +token+ column. For secret keys it is only available in memory immediately
    # after creation (not persisted).
    #
    # @return [String, nil]
    def plaintext_token
      publishable? ? token : @plaintext_token
    end

    # Optional single-channel binding for publishable keys. A bound key
    # server-assigns the request's channel (see Api::V3::ChannelResolution),
    # making channel identity unforgeable instead of client-asserted via the
    # X-Spree-Channel header. See docs/plans/5.6-store-channel-context-and-key-binding.md.
    belongs_to :channel, class_name: 'Spree::Channel', optional: true
    belongs_to :created_by, polymorphic: true, optional: true
    belongs_to :revoked_by, polymorphic: true, optional: true

    # Personal data: where the creating request came from, set by the Admin
    # API and named in the security notice sent to store admins.
    encrypts :created_by_ip_address, support_unencrypted_data: true if ActiveRecord::Encryption.config.has_primary_key?

    validates :name, presence: true
    validates_store_uniqueness :name, soft_delete_column: :revoked_at
    validates :key_type, presence: true, inclusion: { in: KEY_TYPES }
    validates :server_side, inclusion: { in: [true, false] }
    validates :token, presence: true, uniqueness: { scope: spree_base_uniqueness_scope }, if: :publishable?
    validates :token_digest, presence: true, uniqueness: true, if: :secret?
    validates :token_prefix, presence: true, if: :secret?
    validates :scopes, presence: true, if: -> { secret? && scopes_enforceable? }
    validate :validate_known_scopes, if: -> { secret? && scopes_enforceable? }
    # Scopes are fixed for the life of the secret — mirroring Stripe/GitHub/AWS:
    # authority is changed by issuing a new key and revoking the old one, never by
    # re-scoping an existing secret in place. This keeps the audit boundary clean
    # and prevents a shared/leaked key from silently gaining write access. The
    # guard is at the model so every entry point (API, legacy admin, rake tasks)
    # is covered uniformly.
    validate :scopes_immutable, if: -> { secret? && persisted? && scopes_changed? }
    validate :channel_binding_valid, if: -> { channel_id.present? }
    # Like scopes, the binding is fixed for the life of the key — rebinding a
    # live credential to a different channel would silently repoint every
    # client holding it; mint a new key instead.
    validate :channel_immutable, if: -> { persisted? && channel_id_changed? }

    before_validation :generate_token, on: :create
    # A server-side key may tell the Store API which shopper it is calling for
    # (see Api::V3::ClientIp), so anyone holding it chooses the address Spree
    # rate limits them under. On by default, since storefronts call Spree from
    # their own servers; switch it off for a key shipped to a browser or an
    # app. Only publishable keys are read for it, so secret keys ignore it.
    after_create_commit :notify_store_admins, if: -> { (secret? || server_side?) && !skip_admin_notification }
    # Noted on the save that makes the change, since a later save in the same
    # transaction hides it from the commit callback. A key created in that
    # transaction gets the creation email instead. A rolled-back savepoint
    # leaves the note for the outer transaction, which checks the stored value.
    after_update { @server_side_enabled = true if saved_change_to_server_side?(to: true) }
    after_rollback { @server_side_enabled = nil unless self.class.connection.transaction_open? }
    after_create_commit { @server_side_enabled = nil }
    after_update_commit :notify_server_side_enabled

    # Set when a key is minted as part of setting up a store (the CLI's own
    # read-only key), which is not news to anyone. Never persisted.
    attr_accessor :skip_admin_notification

    # Who is changing the key in this request, named in the email sent when
    # it is made server-side. Never persisted.
    attr_accessor :changed_by

    scope :active, -> { where(revoked_at: nil) }
    scope :revoked, -> { where.not(revoked_at: nil) }
    scope :publishable, -> { where(key_type: 'publishable') }
    scope :secret, -> { where(key_type: 'secret') }
    # Keys bound to this channel and to no other. The one place that reads the
    # binding, which becomes a set of channels (docs/plans/6.1-storefront-connection.md).
    scope :bound_only_to, ->(channel) { where(channel_id: channel.id) }

    # Finds an active secret API key by computing the HMAC-SHA256 digest
    # of the provided plaintext token and looking up by +token_digest+.
    #
    # @param plaintext [String] the raw secret key (e.g. "sk_abc123...")
    # @return [Spree::ApiKey, nil] the matching active secret key, or nil
    def self.find_by_secret_token(plaintext)
      return nil if plaintext.blank?

      digest = compute_token_digest(plaintext)
      active.secret.find_by(token_digest: digest)
    end

    # The name, or "Name 2" and so on when one of the store's active keys has
    # it: key names are unique among active keys, whatever their case.
    # @param store [Spree::Store]
    # @param name [String]
    # @return [String]
    def self.free_name(store, name)
      taken = store.api_keys.active.pluck(:name).to_set(&:downcase)
      (1..).lazy.map { |n| n == 1 ? name : "#{name} #{n}" }.find { |candidate| taken.exclude?(candidate.downcase) }
    end

    # Computes the HMAC-SHA256 hex digest for a given plaintext token.
    #
    # @param plaintext [String] the raw token value
    # @return [String] the hex-encoded HMAC-SHA256 digest
    def self.compute_token_digest(plaintext)
      OpenSSL::HMAC.hexdigest('SHA256', hmac_secret, plaintext)
    end

    # Returns the HMAC secret used for token hashing.
    #
    # @return [String] the application's secret key base
    def self.hmac_secret
      Rails.application.secret_key_base
    end

    # @return [Boolean] whether this is a publishable (Store API) key
    def publishable?
      key_type == 'publishable'
    end

    # @return [Boolean] whether this is a secret (Admin API) key
    def secret?
      key_type == 'secret'
    end

    # @return [Boolean] whether this key has not been revoked
    def active?
      revoked_at.nil?
    end

    # Revokes this API key by setting +revoked_at+ to the current time.
    #
    # @param actor [Object, nil] who performed the revocation — an admin user
    #   or another API key (see Spree.actor_classes)
    # @return [Boolean] true if the update succeeded
    def revoke!(actor = nil)
      update!(revoked_at: Time.current, revoked_by: actor)
    end

    # Whether this key carries the given scope. `write_*` implies the matching
    # `read_*`; `read_all` / `write_all` aliases expand to every read / read+write
    # scope respectively.
    #
    # @param scope [String]
    # @return [Boolean]
    def has_scope?(scope)
      scope = scope.to_s
      return true if scopes.include?(scope)
      return true if scope.start_with?('read_') && scopes.include?("write_#{scope.delete_prefix('read_')}")
      return true if scopes.include?('write_all')
      return true if scope.start_with?('read_') && scopes.include?('read_all')

      false
    end

    private

    # Enforce the scope vocabulary on create and whenever scopes change, but
    # not on unrelated updates — revoking a key minted under an older
    # vocabulary (scopes since removed or renamed) must never fail validation.
    def scopes_enforceable?
      new_record? || scopes_changed?
    end

    def validate_known_scopes
      invalid = scopes - self.class.known_scopes
      return if invalid.empty?

      errors.add(:scopes, :unknown_scopes, scopes: invalid.join(', '),
                 message: I18n.t('spree.errors.messages.unknown_scopes', scopes: invalid.join(', ')))
    end

    def scopes_immutable
      errors.add(:scopes, :api_key_scopes_immutable, message: I18n.t('spree.api_key_scopes_immutable'))
    end

    def channel_binding_valid
      if secret?
        errors.add(:channel, :api_key_channel_publishable_only, message: I18n.t('spree.api_key_channel_publishable_only'))
      elsif channel && channel.store_id != store_id
        errors.add(:channel, :api_key_channel_must_belong_to_store, message: I18n.t('spree.api_key_channel_must_belong_to_store'))
      end
    end

    # A secret key can do anything its scopes allow, and a server-side key
    # gets around the Store API's per-IP limits, so every admin hears about a
    # new one — a key nobody recognizes is the first sign of a compromised
    # account.
    def notify_store_admins(email = secret? ? :secret_key_created : :server_side_key_created)
      notice = Spree::ApiKeyMailer.notice_for(self)

      store.users.merge(Spree::Role.admin).find_each do |admin_user|
        Spree::ApiKeyMailer.public_send(email, store, notice, admin_user).deliver_later
      rescue StandardError => e
        # The key already exists; one admin's failed enqueue must neither
        # fail the request nor cost the other admins their notice.
        Rails.error.report(e, source: 'spree.api_keys')
      end
    end

    def notify_server_side_enabled
      enabled = @server_side_enabled
      @server_side_enabled = nil
      return if !enabled || skip_admin_notification || !publishable? || !active?

      notify_store_admins(:server_side_key_enabled) if self.class.exists?(id: id, server_side: true)
    end

    def channel_immutable
      errors.add(:channel, :api_key_channel_immutable, message: I18n.t('spree.api_key_channel_immutable'))
    end

    # Generates the token on creation. For publishable keys, stores the raw token
    # in the +token+ column. For secret keys, computes an HMAC-SHA256 digest stored
    # in +token_digest+, saves the first 12 characters as +token_prefix+ for display,
    # and exposes the raw value via {#plaintext_token} (available only in memory).
    def generate_token
      raw_token = "#{PREFIXES[key_type]}#{SecureRandom.base58(TOKEN_LENGTH)}"

      if secret?
        @plaintext_token = raw_token
        self.token_prefix = raw_token[0, 12]
        self.token_digest = self.class.compute_token_digest(raw_token)
        self.token = nil
      else
        self.token ||= raw_token
      end
    end
  end
end
