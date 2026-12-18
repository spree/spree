module Spree
  module Api
    module V3
      # Owns the request-throttling identity shared by the `rate_limit`
      # declarations in BaseController and the X-RateLimit-Limit /
      # X-RateLimit-Remaining / Retry-After headers set on every v3 response:
      # which bucket a request counts against and which ceiling applies.
      #
      # Secret keys (sk_*) are single server-to-server callers, so each key
      # gets one bucket across the whole API. Publishable keys (pk_*) are
      # shared by every storefront visitor, so their bucket includes the
      # client IP — the limit is per visitor, never per storefront. A
      # server-side publishable key names the visitor in X-Spree-Buyer-IP
      # (see ClientIp); its requests that name no one are the storefront's
      # own and share one bucket per key. Requests without an API key (admin
      # JWT traffic) fall back to the client IP.
      module RateLimitHeaders
        extend ActiveSupport::Concern

        # Shared `scope:` for the API-wide throttle — one bucket per caller
        # across all v3 controllers, instead of Rails' default of one bucket
        # per controller.
        RATE_LIMIT_SCOPE = 'api_v3'.freeze

        # Set in the Rack environment of a request an endpoint makes in this
        # process for one it already counted, such as a store MCP tool's Store
        # API call. A request from outside cannot set it: its headers arrive
        # as `HTTP_*`.
        COUNTED_ENV_KEY = 'spree.rate_limit.counted'.freeze

        included do
          # An endpoint with a limit of its own, which it declares, counts
          # nothing against the API-wide one.
          class_attribute :own_rate_limit, instance_writer: false, default: false

          after_action :set_rate_limit_headers
        end

        private

        # The scope the request's own limit counts under.
        def rate_limit_scope
          RATE_LIMIT_SCOPE
        end

        def rate_limit_ceiling
          if known_secret_key_request?
            Spree::Api::Config[:rate_limit_per_secret_key]
          elsif server_side_request_without_buyer?
            Spree::Api::Config[:rate_limit_per_server_key]
          else
            Spree::Api::Config[:rate_limit_per_key]
          end
        end

        # Secret tokens are digested first — plaintext secrets must never
        # become cache keys (Solid Cache persists them to the database, while
        # the model itself stores only +token_digest+).
        #
        # Only a key that exists picks the bucket. The throttle runs before
        # authentication, so a header value nobody issued would otherwise buy
        # a fresh bucket on every request; it counts under the client IP.
        def rate_limit_bucket
          if known_secret_key_request?
            Spree::ApiKey.compute_token_digest(extract_api_key)
          elsif server_side_request_without_buyer?
            "#{publishable_api_key.token}:server"
          elsif publishable_api_key
            "#{publishable_api_key.token}:#{client_ip}"
          else
            request.remote_ip
          end
        end

        # A secret key that resolves to a live key of a live store.
        def known_secret_key_request?
          secret_key_request? && secret_api_key.present?
        end

        # True for a request the API-wide limit does not count: one an
        # endpoint with its own limit answers, or one made in this process
        # for a request that was counted already.
        def counted_elsewhere?
          own_rate_limit || request.env[COUNTED_ENV_KEY] == true
        end

        def set_rate_limit_headers
          return if request.env[COUNTED_ENV_KEY] == true

          limit = rate_limit_ceiling
          cache_key = ['rate-limit', rate_limit_scope, rate_limit_bucket].join(':')
          count = Rails.cache.read(cache_key)

          return if count.nil?

          response.headers['X-RateLimit-Limit'] = limit.to_s
          response.headers['X-RateLimit-Remaining'] = [limit - count.to_i, 0].max.to_s
          response.headers['Retry-After'] = Spree::Api::Config[:rate_limit_window].to_s if count.to_i >= limit
        end
      end
    end
  end
end
