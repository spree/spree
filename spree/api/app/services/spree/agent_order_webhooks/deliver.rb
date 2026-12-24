# frozen_string_literal: true

module Spree
  module AgentOrderWebhooks
    # Posts a purchase to the address in its agent's profile, signed with the
    # store's key, as the Universal Commerce Protocol asks of a store
    # (https://ucp.dev/2026-08-25/specification/shopping/order/).
    #
    # The UCP order itself is built by `@spree/mcp`, which the storefront
    # serves at `/mcp/orders`: the protocol's shapes live there alone.
    class Deliver
      # The storefront or the agent did not answer as it should. Tried again.
      class Failed < StandardError; end
      # The agent's address is one Spree never calls. Not tried again.
      class Refused < StandardError; end

      ORDER_CAPABILITY = 'dev.ucp.shopping.order'
      REFUSALS = %i[invalid_url scheme_not_allowed private_address].freeze

      PROFILE_MAX_BYTES = 128.kilobytes
      PROFILE_CACHE = 5.minutes
      ORDER_MAX_BYTES = 2.megabytes
      SENT_CACHE = 1.week

      # (see #initialize)
      def self.call(...)
        new(...).call
      end

      # @param purchase [Spree::Order, Spree::OrderGroup]
      # @param event_id [String] names the event, the same on every attempt
      # @param occurred_at [Integer] when it happened, in seconds since the epoch
      def initialize(purchase:, event_id:, occurred_at:)
        @purchase = purchase
        @store = purchase.store
        @event_id = event_id
        @occurred_at = occurred_at
        @snapshot = Snapshot.new(purchase)
      end

      # @return [void]
      # @raise [Failed, Refused]
      def call
        # An agent checks the signature against the store's profile, which a
        # store with no storefront URL does not have.
        return if storefront_url.blank? || !@snapshot.reportable?

        request = { id: @snapshot.id, permalink_url: storefront_url, order: @snapshot.order }.to_json
        digest = Digest::SHA256.hexdigest(request)
        return if Rails.cache.read(sent_key) == digest

        webhook_url = agent_webhook_url
        return if webhook_url.nil?

        post_to_agent(webhook_url, ucp_order(request))
        Rails.cache.write(sent_key, digest, expires_in: SENT_CACHE)
      end

      private

      # @return [String, nil] nil when the agent takes no order updates
      def agent_webhook_url
        result = Spree::GuardedFetch.get(@snapshot.agent_profile_url, max_bytes: PROFILE_MAX_BYTES, cache_for: PROFILE_CACHE)
        ensure_success(result, "The agent's profile")

        profile = parse(result.body, "The agent's profile")
        declared = ['ucp', 'capabilities', ORDER_CAPABILITY].reduce(profile) { |value, key| value[key] if value.is_a?(Hash) }
        configs = Array.wrap(declared).grep(Hash).pluck('config')
        url = configs.grep(Hash).filter_map { |config| config['webhook_url'].presence }.first
        url && https_url(url)
      end

      # @return [String] the UCP order, as the storefront wrote it
      def ucp_order(request)
        result = Spree::GuardedFetch.post(
          "#{storefront_url}/mcp/orders",
          body: request, headers: { 'Content-Type' => 'application/json' }, max_bytes: ORDER_MAX_BYTES, allow_internal: true
        )
        raise Failed, "The storefront's /mcp/orders failed (#{result.error || result.status})" unless result.success?

        # The store signs this answer, so it must at least be the order asked for.
        raise Failed, "The storefront's /mcp/orders answered with no UCP order" unless parse(result.body, 'The storefront')['id'] == @snapshot.id

        result.body
      end

      def post_to_agent(url, body)
        headers = {
          'Content-Type' => 'application/json',
          'UCP-Agent' => %(profile="#{storefront_url}/.well-known/ucp"),
          'Idempotency-Key' => @event_id,
          'Webhook-Id' => @event_id,
          'Webhook-Timestamp' => @occurred_at.to_s
        }
        signed = @store.sign_request(method: 'POST', url: url, headers: headers, body: body)
        ensure_success(Spree::GuardedFetch.post(url, body: body, headers: signed), "The agent's order webhook")
      end

      # Signing reads the address before {Spree::GuardedFetch} checks it.
      def https_url(url)
        uri = URI.parse(url)
        return uri.to_s if uri.is_a?(URI::HTTPS) && uri.host.present?

        raise Refused, "The agent's order webhook is not an https address"
      rescue URI::InvalidURIError
        raise Refused, "The agent's order webhook is not an address"
      end

      def ensure_success(result, subject)
        return if result.success?

        raise REFUSALS.include?(result.error) ? Refused : Failed, "#{subject} failed (#{result.error || result.status})"
      end

      def parse(body, subject)
        parsed = JSON.parse(body)
        parsed.is_a?(Hash) ? parsed : raise(Failed, "#{subject} did not answer with a JSON object")
      rescue JSON::ParserError
        raise Failed, "#{subject} did not answer with JSON"
      end

      # The storefront URL setting alone, never a fallback: it is the address
      # the store's profile is served at.
      def storefront_url
        @storefront_url ||= @store.preferred_storefront_url.presence
      end

      def sent_key
        ['spree/agent_order_webhooks', @purchase.to_gid.to_s]
      end
    end
  end
end
