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
      # Another delivery of the same purchase is under way. Tried again shortly.
      class Busy < StandardError; end

      ORDER_CAPABILITY = 'dev.ucp.shopping.order'
      # `UCP_VERSION` in packages/mcp/src/store/ucp.ts, the version of the order sent.
      UCP_VERSION = '2026-08-25'
      REFUSALS = %i[invalid_url scheme_not_allowed private_address].freeze

      PROFILE_MAX_BYTES = 128.kilobytes
      PROFILE_CACHE = 5.minutes
      ORDER_MAX_BYTES = 2.megabytes
      SENT_CACHE = 1.week
      # Longer than the three requests of a delivery can take.
      CLAIM_TTL = 2.minutes

      # (see #initialize)
      def self.call(...)
        new(...).call
      end

      # @param purchase [Spree::Order, Spree::OrderGroup]
      # @param event_id [String] the event reported, the same on every attempt
      # @param occurred_at [Integer] when it happened, in seconds since the epoch
      def initialize(purchase:, event_id:, occurred_at:)
        @purchase = purchase
        @store = purchase.store
        @event_id = event_id
        @occurred_at = occurred_at
      end

      # @return [void]
      # @raise [Failed, Refused, Busy]
      def call
        # An agent checks the signature against the store's profile, which a
        # store with no storefront URL does not have.
        return if storefront_url.blank?

        one_at_a_time { deliver }
      end

      private

      def deliver
        # Read after the claim, so it holds whatever the delivery before it missed.
        @snapshot = Snapshot.new(current_purchase)
        return unless @snapshot.reportable?

        webhook_url = agent_webhook_url
        return if webhook_url.nil?

        # The token in the agent's own id opens the order, buyer included, so
        # the storefront is sent the cart's id without it.
        request = { id: @snapshot.cart_id, permalink_url: storefront_url, order: @snapshot.order }.to_json
        # An agent that moves to another address has been sent nothing there.
        digest = Digest::SHA256.hexdigest([webhook_url, @snapshot.id, request].to_json)
        return if Rails.cache.read(sent_key) == digest

        body = ucp_order(request)
        ensure_claimed
        # The agent may take a post whose answer never arrives, so until this one
        # is answered nothing is known to be the last it has.
        Rails.cache.delete(sent_key)
        begin
          post_to_agent(webhook_url, body, digest)
        ensure
          # Past the claim, another delivery may have sent a newer order before
          # this one arrived, answered or not. Tried again, so the agent ends
          # with the current one.
          Rails.cache.delete(sent_key) if claim_expired?
        end
        ensure_claimed
        Rails.cache.write(sent_key, digest, expires_in: SENT_CACHE)
      end

      # One action queues several deliveries. Side by side they would each miss
      # what the others sent, and an older order could arrive after a newer one.
      def one_at_a_time
        token = SecureRandom.hex(16)
        @claimed_until = CLAIM_TTL.from_now
        claimed = Rails.cache.write(claim_key, token, unless_exist: true, expires_in: CLAIM_TTL)
        raise Busy, 'Another delivery of this purchase is under way' unless claimed

        yield
      ensure
        # One that ran out, or that the cache dropped early, may be another delivery's by now.
        Rails.cache.delete(claim_key) if claimed && !claim_expired? && Rails.cache.read(claim_key) == token
      end

      # A worker can stall for longer than its claim is kept.
      def claim_expired?
        Time.current >= @claimed_until
      end

      def ensure_claimed
        raise Busy, 'The claim on this purchase ran out' if claim_expired?
      end

      def current_purchase
        purchase_class = @purchase.class
        purchase_class.uncached { purchase_class.where(id: @purchase.id).preload_associations_lazily.take! }
      end

      # @return [String, nil] nil when the agent takes no order updates
      def agent_webhook_url
        result = Spree::GuardedFetch.get(@snapshot.agent_profile_url, max_bytes: PROFILE_MAX_BYTES, cache_for: PROFILE_CACHE)
        ensure_success(result, "The agent's profile")

        profile = parse(result.body, "The agent's profile")
        declared = ['ucp', 'capabilities', ORDER_CAPABILITY].reduce(profile) { |value, key| value[key] if value.is_a?(Hash) }
        # An agent may give each version of the capability its own address.
        ours, others = Array.wrap(declared).grep(Hash).partition { |capability| capability['version'] == UCP_VERSION }
        configs = (ours + others).pluck('config')
        url = configs.grep(Hash).filter_map { |config| config['webhook_url'].presence }.first
        url && https_url(url)
      end

      # @return [String] the UCP order the storefront wrote, under the agent's own id
      def ucp_order(request)
        result = Spree::GuardedFetch.post(
          "#{storefront_url}/mcp/orders",
          body: request, headers: { 'Content-Type' => 'application/json' }, max_bytes: ORDER_MAX_BYTES, allow_internal: true
        )
        raise Failed, "The storefront's /mcp/orders failed (#{result.error || result.status})" unless result.success?

        # The store signs this answer, so it must at least be the order asked for.
        order = parse(result.body, 'The storefront')
        raise Failed, "The storefront's /mcp/orders answered with no UCP order" unless order['id'] == @snapshot.cart_id

        JSON.generate(order.merge('id' => @snapshot.id, 'checkout_id' => @snapshot.id))
      end

      def post_to_agent(url, body, digest)
        # A retry can carry a newer order, which an agent would take for one it
        # already has under the same id. The same order keeps its id.
        message_id = "#{@event_id}-#{digest.first(16)}"
        headers = {
          'Content-Type' => 'application/json',
          'UCP-Agent' => %(profile="#{storefront_url}/.well-known/ucp"),
          'Idempotency-Key' => message_id,
          'Webhook-Id' => message_id,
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
        ['spree/agent_order_webhooks', @store.id, @purchase.prefixed_id]
      end

      def claim_key
        [*sent_key, 'claim']
      end
    end
  end
end
