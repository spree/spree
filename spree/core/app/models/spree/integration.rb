module Spree
  class Integration < Spree.base_class
    has_prefix_id :int

    # Raised by {#parse_webhook_event} when a webhook's signature is missing
    # or does not match this integration's secret. The webhook controller
    # answers 401, so the sender knows its configuration is wrong rather than
    # retrying forever.
    WebhookSignatureError = Class.new(StandardError)

    # The most of a request or response body one call log row keeps. A tax
    # code search can answer a thousand records, and the log is for reading.
    LOG_BODY_LIMIT = 32.kilobytes

    include Spree::SingleStoreResource
    include Spree::PreferenceSchema
    include Spree::SecretPreferences
    include Spree::ProviderListing


    # Spree::Current.integrations snapshots the active set for the request;
    # connecting or deactivating one mid-request (the activate-and-verify
    # flow does) must not leave later reads serving the stale snapshot.
    after_commit -> { Spree::Current.integrations = nil }

    registers_subclasses_via { registered_classes }

    # Integration classes registered via +Spree.integrations+. Entries may be
    # class-name strings (the documented extension form) or classes.
    #
    # @return [Array<Class>]
    def self.registered_classes
      Spree.integrations.map { |entry| entry.is_a?(Class) ? entry : entry.to_s.constantize }
    end

    #
    # Associations
    #
    belongs_to :store, class_name: 'Spree::Store', touch: true
    has_many :logs, class_name: 'Spree::IntegrationLog', dependent: :delete_all

    #
    # Validations
    #
    validates :type, presence: true
    validates :store, presence: true, uniqueness: { scope: :type }
    # An unregistered type can't be configured or displayed — reject it at
    # save rather than surfacing as a broken card in the dashboard. On change
    # only, so rows survive their gem being uninstalled.
    validate :type_must_be_registered, if: :type_changed?
    # Verify-before-activate (decisions.md 2026-08-06, amended 2026-12-10):
    # going live, or changing what a live integration connects with, runs the
    # connection check, and a failure refuses the save with the seller's
    # message attached. Other saves never make a network call.
    validate :must_connect, if: -> { active? && (will_save_change_to_active? || connection_preferences_changed?) }

    #
    # Scopes
    #
    scope :active, -> { where(active: true) }
    # A row an uninstalled gem left behind names a class that no longer loads,
    # and instantiating it would raise ActiveRecord::SubclassNotFound.
    scope :registered, -> { where(type: ['Spree::Integration', *Spree.integrations.map(&:to_s)]) }

    # This attribute is used to temporarily store connection-related error messages
    # that can be displayed to users when testing or validating integration connections.
    # It is not persisted to the database and is reset on each new connection attempt.
    # @param message [String, nil] The error message to be stored
    # @return [String, nil] The current error message
    attr_accessor :connection_error_message

    # Associates the integration to a group.
    # The name is read as a translation key under +spree.+ to display the group name.
    # Leave blank to leave the integration ungrouped.
    def self.integration_group
      nil
    end

    # One-line marketing description shown on the integration's gallery card.
    # Localize by shipping a Rails translation instead (or additionally):
    # `spree.integrations.<api_type>.description` wins over this fallback.
    #
    # @return [String, nil]
    def self.description
      nil
    end

    # Description for the current locale: the gem's Rails translation when
    # present, otherwise the {.description} fallback. Named per the
    # human_name/human_description convention of the rule families.
    #
    # @return [String, nil]
    def self.human_description
      I18n.t("spree.integrations.#{api_type}.description", default: description)
    end

    # Wire entries for the admin types-discovery endpoint — every registered
    # integration with its gallery metadata and configuration schema, stably
    # ordered by name.
    #
    # @return [Array<Hash>]
    def self.discovery_entries
      registered_classes.map do |klass|
        {
          type: klass.api_type,
          name: klass.integration_name,
          group: klass.integration_group,
          description: klass.human_description,
          **klass.provider_listing,
          call_log: klass.call_log?,
          schema: klass.preference_json_schema
        }
      end.sort_by { |entry| entry[:name] }
    end

    def self.integration_name
      name.demodulize.titleize.strip
    end

    # The preferences {#can_connect?} depends on. Changing one on an active
    # integration runs the check again, so a mistyped key cannot go live
    # unnoticed. None by default, so other edits never make a network call.
    #
    # @return [Array<Symbol>]
    def self.connection_preferences
      []
    end

    # Whether this integration records its calls with {#log_call}, so the
    # admin offers its log.
    #
    # @return [Boolean]
    def self.call_log?
      false
    end

    # The permission a caller needs to read the request and response bodies of
    # logged calls, because they carry what the service was sent, such as an
    # order's addresses. The integrations permission alone sees each call's
    # outcome and timing.
    #
    # @return [String]
    def self.call_log_body_permission
      'read_orders'
    end

    # Wire shorthand for the admin API. Provider gems follow the
    # `SpreeEasyPost::Integration` convention, where demodulizing collapses
    # every gem to 'integration' — so classes named exactly `Integration`
    # derive the shorthand from their outer module instead
    # (`SpreeEasyPost` → 'easy_post').
    def self.api_type
      return super unless name.demodulize == 'Integration'

      outer = name.deconstantize.delete_prefix('Spree')
      return super if outer.blank?

      outer.underscore
    end

    def name
      self.class.integration_name
    end

    # Verifies and parses a provider webhook addressed to this integration.
    #
    # The base implementation accepts nothing: an integration that takes
    # webhooks overrides this, verifies the signature against its own secret
    # (raising {WebhookSignatureError} when it is missing or wrong), and
    # returns the event translated into vocabulary core understands. Carrier
    # integrations return {Spree::Deliveries::UpdateTracking} keyword
    # arguments plus +tracking_code+; +nil+ means "not an event we act on",
    # which the endpoint acknowledges without doing anything.
    #
    # @param _raw_post [String] the request body exactly as received — HMAC
    #   signatures are computed over the raw bytes, so it must not be re-parsed
    #   or re-encoded before verification
    # @param _headers [#[]] the request headers
    # @return [Hash, nil]
    def parse_webhook_event(_raw_post, _headers)
      nil
    end

    # Template keys ({Spree.editable_email_templates}) of the customer emails
    # this integration sends in Spree's place while it is active, so Spree
    # skips them (see {Spree::Store#sends_customer_email?}).
    #
    # Never list an email whose link carries a token Spree must later redeem
    # (password reset, data export, a digital download): the integration's
    # copy could not carry a working link.
    #
    # @return [Array<String>]
    def replaced_customer_emails
      []
    end

    # Checks if the integration can establish a connection.
    # This is a base implementation that always returns true.
    # Subclasses should override this method to implement their own connection validation logic.
    # @return [Boolean] true if the integration can connect, false otherwise
    def can_connect?
      true
    end

    # Records one call to the third-party service.
    #
    # Written once the caller's transaction is over, committed or rolled
    # back: a failed call usually raises out of the transaction it was made
    # in, and a row written inside it would vanish with exactly the calls a
    # merchant opens the log to find. Never on a second connection, which on
    # SQLite would wait for the caller's write lock.
    #
    # A failure to write is reported and swallowed, so the log never fails
    # the call it records.
    #
    # @param operation [String, Symbol] what was called
    # @param status [Integer, nil] the HTTP status, nil when nothing answered
    # @param duration_ms [Integer]
    # @param request [Hash, Array, String, nil] the body sent
    # @param response [Hash, Array, String, nil] the body received
    # @param error [String, nil] what failed: the network error when nothing
    #   answered, or the refusal in an answer whose status said success
    # @return [void]
    def log_call(operation:, status:, duration_ms:, request:, response:, error: nil)
      attributes = {
        operation: operation.to_s, status: status, duration_ms: duration_ms.to_i,
        # Cut to the string column's width, which MySQL enforces.
        error: error&.to_s&.truncate(255),
        request: loggable_body(request), response: loggable_body(response)
      }

      # The id is read once the transaction is over: activation makes its
      # calls while validating, before a new integration is inserted. One
      # that was never saved has nowhere to keep them.
      after_transaction { write_log(attributes) if persisted? }
    rescue StandardError => e
      report_log_failure(e)
    end

    private

    # Runs the block when no joinable transaction is open, re-checking after
    # each one ends: a savepoint rolled back inside a still-open transaction
    # defers again to the one around it. A test suite's own transaction is
    # not joinable, so it counts as none.
    def after_transaction(&block)
      transaction = Spree::IntegrationLog.with_connection(&:current_transaction)
      return yield unless transaction.joinable?

      # A transaction ends in exactly one of the two, and a committed savepoint
      # hands both to the one around it, so the block runs once.
      rerun = -> { after_transaction(&block) }
      transaction.after_commit(&rerun)
      transaction.after_rollback(&rerun)
    end

    # A copy taken now, since the row is written later and the caller may
    # change the body meanwhile. One past the limit is kept as the start of
    # its JSON, marked as cut, and cut further until its own encoding fits:
    # escaping can at most double the preview, so half the excess goes each time.
    # One that cannot be encoded, such as a binary error page, is replaced by a
    # note, so the call it belongs to is still recorded.
    def loggable_body(body)
      return body if body.nil?

      json = body.to_json
      return JSON.parse(json) if json.bytesize <= LOG_BODY_LIMIT

      preview = json.byteslice(0, LOG_BODY_LIMIT)
      loop do
        truncated = { 'truncated' => true, 'bytes' => json.bytesize, 'preview' => preview.scrub('') }
        excess = truncated.to_json.bytesize - LOG_BODY_LIMIT
        return truncated if excess <= 0

        preview = preview.byteslice(0, [preview.bytesize - ((excess + 1) / 2), 0].max)
      end
    rescue JSON::GeneratorError, EncodingError => e
      { 'unreadable' => true, 'reason' => e.class.name }
    end

    def write_log(attributes)
      Spree::IntegrationLog.create!(attributes.merge(integration: self))
    rescue StandardError => e
      report_log_failure(e)
    end

    def report_log_failure(error)
      Rails.error.report(error, handled: true, context: { integration_id: id }, source: 'spree.core')
    end

    def type_must_be_registered
      return if type.blank?
      # An empty registry means no integration gem is installed — nothing to
      # validate against (and the admin API resolves types through the
      # registry anyway, so nothing unregistered arrives from there).
      return if Spree.integrations.empty?
      return if Spree.integrations.map(&:to_s).include?(type)

      errors.add(:type, :integration_type_not_registered, message: I18n.t('spree.errors.messages.integration_type_not_registered'))
    end

    # On :base, not :active — the seller's message ("This api key is no
    # longer active…") is a record-level failure, and an attribute error
    # would render with the humanized attribute prepended ("Active This
    # api key…").
    def must_connect
      return if can_connect?

      errors.add(:base, connection_error_message.presence || I18n.t('spree.errors.messages.integration_connection_failed'))
    end

    # Compared key by key, because the other preferences share the columns and
    # switching, say, logging changes them too. A secret is read from either
    # column: it is moved out of `preferences` only once validation has run.
    def connection_preferences_changed?
      return false unless will_save_change_to_preferences? || will_save_change_to_secret_preferences?

      stored = merged_preferences(attribute_in_database(:preferences), attribute_in_database(:secret_preferences))
      current = merged_preferences(preferences, secret_preferences)
      self.class.connection_preferences.any? { |key| stored[key.to_s] != current[key.to_s] }
    end

    # A secret still in `preferences` is the newer value, as in
    # {Spree::SecretPreferences#separated_secret_preferences}.
    def merged_preferences(plain, secret)
      secret.to_h.stringify_keys.merge(plain.to_h.stringify_keys)
    end
  end
end
