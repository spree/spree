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
      # own and share one bucket per key. An OAuth access token the Admin API
      # accepts gets its own bucket: hosted assistants share their outgoing
      # addresses, so an address does not tell two connections apart. Other
      # requests without an API key (admin JWT traffic) fall back to the
      # client IP.
      module RateLimitHeaders
        extend ActiveSupport::Concern

        # Shared `scope:` for the API-wide throttle — one bucket per caller
        # across all v3 controllers, instead of Rails' default of one bucket
        # per controller.
        RATE_LIMIT_SCOPE = 'api_v3'.freeze

        included do
          # Turned off by an endpoint that counts its requests another way.
          class_attribute :api_wide_rate_limit, instance_writer: false, default: true

          after_action :set_rate_limit_headers
        end

        private

        def count_against_api_wide_limit?
          api_wide_rate_limit? && !request.env[Spree::AgentTools::ApiDispatch::RATE_LIMIT_COUNTED]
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
        # Only a key or token that exists picks the bucket. The throttle runs
        # before authentication, so a header value nobody issued would otherwise
        # buy a fresh bucket on every request; it counts under the client IP.
        def rate_limit_bucket
          if known_secret_key_request?
            Spree::ApiKey.compute_token_digest(extract_api_key)
          elsif rate_limited_oauth_token
            "oauth_token:#{rate_limited_oauth_token.id}"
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

        # The live token an Admin API request authenticates with.
        def rate_limited_oauth_token
          admin_oauth_token if respond_to?(:admin_oauth_token, true)
        end

        # Where Rails' `rate_limit` keeps this caller's API-wide count.
        def rate_limit_cache_key
          ['rate-limit', RATE_LIMIT_SCOPE, rate_limit_bucket].join(':')
        end

        def set_rate_limit_headers
          limit = rate_limit_ceiling
          count = Rails.cache.read(rate_limit_cache_key)

          return if count.nil?

          response.headers['X-RateLimit-Limit'] = limit.to_s
          response.headers['X-RateLimit-Remaining'] = [limit - count.to_i, 0].max.to_s
          response.headers['Retry-After'] = Spree::Api::Config[:rate_limit_window].to_s if count.to_i >= limit
        end
      end
    end
  end
end
