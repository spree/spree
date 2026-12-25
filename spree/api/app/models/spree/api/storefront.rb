module Spree
  module Api
    # The store's storefront: the address customers shop at, and storefront
    # sync, a webhook endpoint there that clears the storefront's cache on each
    # event. Sets both up, and reads how sync is doing from what the storefront
    # answered.
    class Storefront
      delegate :storefront_access, :guest_checkout, :company_registration, :auto_approve_companies,
               :require_company_email_confirmation,
               :always_include_confirm_step, :company_field_enabled, :address_requires_phone, to: :@store

      # Where the Spree Next.js storefront receives webhooks, on its own origin.
      WEBHOOK_PATH = '/api/webhooks/spree'.freeze

      # The name of the endpoint sync creates, which is how it finds it again
      # once the storefront URL changes.
      ENDPOINT_NAME = 'Storefront'.freeze

      # The events the storefront clears its cache on.
      EVENTS = %w[
        product.created product.updated product.deleted
        product.activated product.approved product.drafted product.archived
        collection.created collection.updated collection.deleted collection.published collection.unpublished
        product_collection.created product_collection.deleted
        category.created category.updated category.deleted category.published category.unpublished
        product_category.created product_category.deleted
        seller.created seller.updated seller.deleted seller.approved seller.suspended seller.rejected
        store.updated
      ].freeze

      STATUSES = %w[
        not_connected sync_off needs_update sync_paused checking unknown working
        key_missing key_mismatch unsupported unreachable
      ].freeze

      TEST_EVENT = 'webhook.test'.freeze

      # How long a test event may stay unanswered before its answer counts as unknown.
      CHECK_WINDOW = 1.minute

      # The storefront answers 503 without a key and 401 with a different one.
      FAILURES = { 503 => 'key_missing', 401 => 'key_mismatch', 404 => 'unsupported' }.freeze

      # @param store [Spree::Store]
      def initialize(store)
        @store = store
      end

      # @return [String, nil] the address customers shop at
      def storefront_url
        @store.preferred_storefront_url.presence
      end

      # @param origin [String]
      # @return [Boolean] whether pages there may already call the Store API
      def allowed?(origin)
        @store.allowed_origins.exists?(origin: origin)
      end

      # Saves the storefront URL, with any other unsaved change to the store,
      # and allows it to call the Store API.
      #
      # @param origin [String] from {Spree::AllowedOrigin.normalize_origin}
      # @param allow_new_origin [Boolean] whether an address the store does not allow yet may be added
      # @return [Boolean] false when the address is new and may not be added
      def connect!(origin, allow_new_origin:)
        return false unless allowed?(origin) || allow_new_origin

        @store.transaction do
          @store.allowed_origins.find_or_create_by!(origin: origin) if allow_new_origin
          @store.update!(preferred_storefront_url: origin)
        end
        @endpoint = nil
        true
      end

      # @return [String, nil] where the storefront receives events, nil without a storefront URL
      def webhook_url
        storefront_url&.then { |address| "#{address.sub(%r{/+\z}, '')}#{WEBHOOK_PATH}" }
      end

      # The endpoint at {#webhook_url}, or the one sync left at an old storefront URL.
      # One added by hand for another storefront is not sync's to move.
      #
      # @return [Spree::WebhookEndpoint, nil]
      def endpoint
        return if webhook_url.nil?

        @endpoint ||= @store.webhook_endpoints.find_by(url: webhook_url) ||
                      @store.webhook_endpoints.where(name: ENDPOINT_NAME).order(created_at: :desc, id: :desc).
                      detect { |candidate| candidate.url.end_with?(WEBHOOK_PATH) }
      end

      # The events the endpoint should receive: the storefront's, plus any it
      # already has. None means every event, and stays so.
      #
      # @return [Array<String>]
      def subscriptions
        return EVENTS if endpoint.nil?

        endpoint.subscriptions.blank? ? [] : endpoint.subscriptions | EVENTS
      end

      # @return [Boolean] whether the endpoint is at the storefront and receives all its events
      def up_to_date?
        endpoint.present? && endpoint.url == webhook_url && EVENTS.all? { |event| endpoint.subscribed_to?(event) }
      end

      # @return [Boolean] whether the storefront is being sent events
      def sync_on?
        up_to_date? && endpoint.active? && !endpoint.auto_disabled?
      end

      # @return [String] one of {STATUSES}
      def status
        return 'not_connected' if webhook_url.nil?
        return 'sync_off' if endpoint.nil?
        return 'needs_update' unless up_to_date?
        return 'sync_paused' unless sync_on?
        return 'checking' if pending_test && pending_test.created_at > CHECK_WINDOW.ago
        return 'unknown' if answer.nil?
        return 'working' if answer.successful?

        FAILURES.fetch(answer.response_code, 'unreachable')
      end

      # @return [Time, nil] when the storefront last answered, or failed to
      def checked_at
        answer&.delivered_at if sync_on?
      end

      # Creates the endpoint, or moves, completes or resumes the one there is,
      # which keeps its key.
      #
      # @return [void]
      # @raise [ActiveRecord::RecordInvalid] when the storefront URL cannot receive webhooks
      def turn_on_sync!
        if endpoint.nil?
          @endpoint = @store.webhook_endpoints.create!(name: ENDPOINT_NAME, url: webhook_url, subscriptions: subscriptions)
        elsif !sync_on?
          endpoint.update!(url: webhook_url, subscriptions: up_to_date? ? endpoint.subscriptions : subscriptions, active: true)
          forget_answers
        end
      end

      # Gives the storefront a new key; the current one stops working. Events
      # still queued are sent with the new one.
      #
      # @return [void]
      def renew_key!
        endpoint.renew_secret_key!
        forget_answers
      end

      # Names the current key without revealing it, so a caller can tell
      # whether the key it holds or saw is still the one in use.
      #
      # @return [String, nil]
      def key_id
        endpoint && Digest::SHA256.hexdigest(endpoint.secret_key).first(16)
      end

      # Sends a test event, whose answer {#status} then reports.
      #
      # @return [void]
      def check!
        endpoint.send_test!
        forget_answers
      end

      # @return [String, nil] the key, only on the instance that created or renewed it
      def secret_key
        endpoint&.secret_key_for_response
      end

      private

      def forget_answers
        @pending_test = @answer = nil
      end

      def pending_test
        @pending_test ||= endpoint.webhook_deliveries.for_event(TEST_EVENT).pending.recent.first
      end

      # The latest answer from the endpoint as it is now. A test sent since and never answered makes it out of date.
      def answer
        @answer ||= begin
          latest = endpoint.current_deliveries.where.not(delivered_at: nil).order(delivered_at: :desc).first
          latest unless latest && pending_test && pending_test.created_at > latest.delivered_at
        end
      end
    end
  end
end
