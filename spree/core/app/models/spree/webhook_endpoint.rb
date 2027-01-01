# frozen_string_literal: true

require 'ssrf_filter'
require 'resolv'

module Spree
  class WebhookEndpoint < Spree.base_class
    has_prefix_id :whe  # Stripe: we_

    acts_as_paranoid

    include Spree::SingleStoreResource

    encrypts :secret_key, deterministic: true if Rails.configuration.active_record.encryption.include?(:primary_key)

    has_many :webhook_deliveries, class_name: 'Spree::WebhookDelivery', dependent: :destroy_async

    validates :url, presence: true
    validates_store_uniqueness :url
    # Only when it changes: an endpoint saved under the looser check that came
    # before must still be disabled and re-enabled.
    validates :url, url: { message: :invalid_url }, if: :will_save_change_to_url?
    validates :active, inclusion: { in: [true, false] }
    validate :url_must_not_resolve_to_private_ip, if: -> { !Rails.env.development? && url.present? && url_changed? }
    validate :subscriptions_must_be_event_patterns, if: :will_save_change_to_subscriptions?

    attribute :subscriptions, default: -> { [] }
    normalizes :subscriptions, apply_to_nil: true, with: ->(value) { Array(value).map { |entry| entry.to_s.strip }.reject(&:empty?).uniq }

    before_create :generate_secret_key
    after_create  { @reveal_secret_in_response = true }
    # Re-enabling via a direct `update(active: true)` (e.g., the dashboard's
    # edit form) must also clear the auto-disable bookkeeping so the endpoint
    # rejoins the `enabled` scope. `#enable!` handles this too, but we can't
    # rely on every call site using it.
    before_save :clear_disabled_state_when_reactivated
    before_update :renew_configuration_version

    self.whitelisted_ransackable_attributes = %w[name url active]
    search_by :url

    scope :active, -> { where(active: true) }
    scope :inactive, -> { where(active: false) }
    scope :enabled, -> { active.where(disabled_at: nil) }

    # Whether +url+ targets a host the operator trusts despite it resolving to
    # a private address — e.g. a storefront Service in the same Kubernetes
    # cluster. Set via +Spree::Api::Config.webhooks_allowed_internal_hosts+
    # (SPREE_WEBHOOKS_ALLOWED_INTERNAL_HOSTS): an entry matches that exact
    # host, or with a leading dot (".svc.cluster.local") any host under it.
    # Matching is case-insensitive. Operator config only, so a store admin
    # can never point a webhook at an internal address.
    #
    # @param url [String]
    # @return [Boolean]
    def self.allowed_internal_host?(url)
      host = URI.parse(url.to_s).hostname&.downcase
      return false if host.blank?

      allowed_internal_hosts.any? do |entry|
        entry.start_with?('.') ? host.end_with?(entry) : host == entry
      end
    rescue URI::InvalidURIError
      false
    end

    # Spree::Api::Config only exists when spree_api is loaded; without it no
    # webhook is ever delivered, so there is nothing to allow.
    def self.allowed_internal_hosts
      return [] unless defined?(Spree::Api::Config)

      Array(Spree::Api::Config.webhooks_allowed_internal_hosts).filter_map do |entry|
        entry = entry.to_s.strip.downcase
        entry if entry.present? && entry != '.'
      end
    end
    private_class_method :allowed_internal_hosts

    # Returns the plaintext `secret_key` only on the create response.
    #
    # `@reveal_secret_in_response` is set by the `after_create` callback above
    # — a per-instance flag, not derived from `previous_changes`, so a reload
    # or any subsequent save can't accidentally re-expose the secret.
    #
    # @return [String, nil]
    def secret_key_for_response
      @reveal_secret_in_response ? secret_key : nil
    end

    # Replaces the key that signs deliveries; the old one stops working at
    # once. The new one is readable through {#secret_key_for_response} on this
    # instance only.
    #
    # @return [void]
    def renew_secret_key!
      update!(secret_key: SecureRandom.hex(32))
      @reveal_secret_in_response = true
    end

    # The deliveries last sent with the URL and key the endpoint has now. The
    # outcome of any other says nothing about the endpoint as it is.
    #
    # @return [ActiveRecord::Relation<Spree::WebhookDelivery>]
    def current_deliveries
      webhook_deliveries.where(configuration_version: configuration_version)
    end

    # Number of consecutive failed deliveries before auto-disabling
    AUTO_DISABLE_THRESHOLD = 15

    MAX_SUBSCRIPTIONS = 200
    MAX_SUBSCRIPTION_LENGTH = 100
    SUBSCRIPTION_SEGMENT = /\A[a-zA-Z0-9_-]+\z/

    # Whether +value+ is a shape `subscriptions` accepts: `*`, an event name,
    # or a name with `*` in place of whole segments (`order.*`, `*.created`).
    # Anything else — regexp syntax above all — is refused before it is
    # stored, so the matcher only ever sees names and segment wildcards.
    #
    # @param value [Object]
    # @return [Boolean]
    def self.event_pattern?(value)
      return false unless value.is_a?(String) && value.length.between?(1, MAX_SUBSCRIPTION_LENGTH)

      value.split('.', -1).all? { |segment| segment == '*' || segment.match?(SUBSCRIPTION_SEGMENT) }
    end

    # Check if this endpoint is subscribed to a specific event.
    #
    # Events whose payload carries a live credential (a password reset token)
    # reach only an endpoint that names them — never through `*` or a pattern —
    # since receiving one is as good as holding the account.
    #
    # @param event_name [String] the event name to check
    # @return [Boolean]
    def subscribed_to?(event_name)
      return subscriptions.to_a.include?(event_name) if Spree::Events.catalog.credential?(event_name)
      return true if subscriptions.blank?

      subscriptions.any? { |subscription| Spree::Event.matches?(event_name, subscription) }
    end

    # The credential-carrying events this endpoint names.
    #
    # @return [Array<Spree::Events::Catalog::Entry>]
    def credential_subscriptions
      Spree::Events.catalog.credential_events(subscriptions.to_a)
    end

    # The catalog keys a caller needs to point an endpoint at +subscriptions+.
    #
    # An endpoint receives the full record each event is about, so routing
    # events to a URL is no wider than reading those records: each subscribed
    # subject needs its read permission (the one the delivery log asks before
    # showing a payload), and a credential event the permission it names. A
    # pattern on one subject needs that subject's key. A pattern whose subject
    # is a wildcard can match any subject, including events nobody declared,
    # so it needs every subject's key and customer access, the fallback for an
    # unknown payload.
    #
    # @param subscriptions [Array<String>, nil] as given; normalized like the column
    # @return [Array<String>]
    def self.permissions_to_receive(subscriptions)
      entries = normalize_value_for(:subscriptions, subscriptions)
      entries = ['*'] if entries.empty?

      keys = Spree::Events.catalog.credential_events(entries).map(&:credential_permission)
      entries.each do |entry|
        names = [entry]
        subject = entry.split('.').first
        if subject.include?('*')
          names = Spree::Events.catalog.webhook_events.reject(&:credential?).map(&:name) << 'customer'
        elsif entry.include?('*')
          names = [subject]
        end
        keys.concat(names.map { |name| Spree::WebhookDelivery.payload_permission_key_for(name) })
      end
      keys.compact.uniq
    end

    # The catalog keys needed to change this endpoint's URL. A delivery goes
    # to the URL the endpoint has when it runs, so repointing the endpoint
    # also sends whatever is still queued or being retried, a password reset
    # included.
    #
    # @return [Array<String>]
    def permissions_to_repoint
      names = webhook_deliveries.outstanding.distinct.pluck(:event_name)
      names.empty? ? [] : self.class.permissions_to_receive(names)
    end

    # Returns all events this endpoint is subscribed to
    #
    # @return [Array<String>]
    def subscribed_events
      return ['*'] if subscriptions.blank?

      subscriptions
    end

    # Send a test/ping webhook to verify the endpoint is reachable.
    # Creates a delivery record and queues it for delivery.
    #
    # @return [Spree::WebhookDelivery]
    def send_test!
      delivery = webhook_deliveries.create!(
        event_name: 'webhook.test',
        payload: {
          id: SecureRandom.uuid,
          name: 'webhook.test',
          created_at: Time.current.iso8601,
          data: { message: 'This is a test webhook from Spree.' },
          metadata: { spree_version: Spree.version }
        }
      )

      delivery.queue_for_delivery!
      delivery
    end

    # Disable this endpoint due to repeated failures.
    # Sends a notification email to the store staff.
    #
    # @param reason [String]
    # @param notify [Boolean] whether to send an email notification (default: true)
    def disable!(reason: 'Automatically disabled after repeated delivery failures', notify: true)
      update!(active: false, disabled_reason: reason, disabled_at: Time.current)
      notify_disabled if notify
    end

    # Re-enable a previously disabled endpoint.
    def enable!
      update!(active: true, disabled_reason: nil, disabled_at: nil)
    end

    # Check if the endpoint was auto-disabled
    #
    # @return [Boolean]
    def auto_disabled?
      disabled_at.present?
    end

    # Check if auto-disable threshold has been reached
    # and disable if so.
    def check_auto_disable!
      # Locked, so a new key or URL cannot land between the count and the switch.
      disabled = with_lock do
        next false if auto_disabled? || !failing_repeatedly?

        disable!(notify: false)
        true
      end

      notify_disabled if disabled
    end

    private

    # Queued after the disable is committed, so the notice reads the state it
    # announces. A notice that cannot be queued is reported rather than raised:
    # the endpoint is disabled either way, and the caller (a webhook delivery)
    # has nothing to retry.
    def notify_disabled
      # An adapter that refuses the job returns false instead of raising.
      return if Spree::WebhookMailer.endpoint_disabled(self).deliver_later

      report_notice_failure(RuntimeError.new('The endpoint disabled notice was not queued'))
    rescue StandardError => e
      report_notice_failure(e)
    end

    def report_notice_failure(error)
      Rails.error.report(error, context: { webhook_endpoint_id: id }, source: 'spree.webhooks')
    end

    def failing_repeatedly?
      failures = current_deliveries.failed.where.not(delivered_at: nil).order(delivered_at: :desc).
                 limit(AUTO_DISABLE_THRESHOLD).pluck(:delivered_at)
      return false if failures.size < AUTO_DISABLE_THRESHOLD

      last_success = current_deliveries.successful.maximum(:delivered_at)
      last_success.nil? || failures.last > last_success
    end

    # Switching a failing endpoint back on starts its failure count again.
    def renew_configuration_version
      return unless will_save_change_to_url? || will_save_change_to_secret_key? || (will_save_change_to_active? && active)

      self.configuration_version = SecureRandom.uuid
    end

    def generate_secret_key
      self.secret_key ||= SecureRandom.hex(32)
    end

    def subscriptions_must_be_event_patterns
      entries = subscriptions.to_a
      errors.add(:subscriptions, :too_many, count: MAX_SUBSCRIPTIONS) if entries.size > MAX_SUBSCRIPTIONS

      rejected = entries.reject { |entry| self.class.event_pattern?(entry) }
      return if rejected.empty?

      errors.add(:subscriptions, :invalid_pattern, entries: rejected.first(5).map { |entry| entry.truncate(40) }.join(', '))
    end

    def clear_disabled_state_when_reactivated
      return unless will_save_change_to_active? && active

      self.disabled_at = nil
      self.disabled_reason = nil
    end

    def url_must_not_resolve_to_private_ip
      return if self.class.allowed_internal_host?(url)

      uri = URI.parse(url)
      blacklist = SsrfFilter::IPV4_BLACKLIST + SsrfFilter::IPV6_BLACKLIST
      addresses = host_addresses(uri.host)
      if addresses.any? { |addr| blacklist.any? { |range| range.include?(IPAddr.new(addr)) } }
        errors.add(:url, :internal_address_not_allowed)
      end
    rescue URI::InvalidURIError, Resolv::ResolvError, IPAddr::InvalidAddressError, ArgumentError
      # URI format validation handles invalid URLs; DNS failures are not SSRF
    end

    # A literal address first — including the forms a resolver answers
    # nothing for, such as a bracketed IPv6 address, `127.1`, or a decimal or
    # hex IPv4 — then DNS for a hostname.
    def host_addresses(host)
      literal = host.to_s.delete_prefix('[').delete_suffix(']')
      Socket.getaddrinfo(literal, nil, nil, Socket::SOCK_STREAM, nil, Socket::AI_NUMERICHOST).map { |entry| entry[3] }.uniq
    rescue SocketError
      Resolv.getaddresses(host)
    end
  end
end
