require 'ipaddr'
require 'resolv'

module Spree
  module Api
    module V3
      # The address a request is counted and recorded under.
      #
      # A storefront that calls the Store API from its own server sends every
      # shopper's request from one address, so per-IP limits would lock the
      # whole shop out at once. A publishable key marked +server_side+ may
      # therefore name the shopper in the X-Spree-Buyer-IP header, like
      # Shopify's Shopify-Storefront-Buyer-IP. The header is ignored on any
      # other key and outside the Store API: whoever holds a server-side key
      # chooses the address they are counted under.
      module ClientIp
        extend ActiveSupport::Concern

        BUYER_IP_HEADER = 'X-Spree-Buyer-IP'.freeze

        included do
          class_attribute :accepts_buyer_ip, instance_writer: false, default: false
        end

        class_methods do
          # Caps a server-side key's shopper-named requests to an endpoint
          # across every buyer IP. The per-IP limit alone would let whoever
          # holds the key name a new address on each request and try
          # passwords or send emails without end. Shares rate_limit_per_key,
          # which otherwise counts per key and IP.
          def rate_limit_per_server_key(name, **options)
            limit = Spree::Api::Config[:rate_limit_per_key]

            rate_limit to: limit, within: Spree::Api::Config[:rate_limit_window].seconds,
                       store: Rails.cache, name: "#{name}-server-key",
                       by: -> { publishable_api_key.id },
                       if: :buyer_named_request?,
                       with: -> { render_rate_limited(limit: limit) },
                       **options
          end
        end

        private

        # The shopper's address from X-Spree-Buyer-IP when a server-side key
        # sent one, otherwise the address Rails resolved for the connection.
        def client_ip
          @client_ip ||= buyer_ip || request.remote_ip
        end

        # Where a refresh token was issued from, recorded on the token.
        def request_env_for_token
          { ip_address: client_ip, user_agent: request.user_agent&.truncate(255) }
        end

        # True for a server-side key's request that names no shopper: a cached
        # catalog read, a sitemap or a build step. Those all come from the
        # storefront's servers, so they share one bucket per key.
        def server_side_request_without_buyer?
          server_side_key_request? && request.headers[BUYER_IP_HEADER].blank?
        end

        # Refuses a server-side key's request whose X-Spree-Buyer-IP is not a
        # single address. A storefront forwarding a whole x-forwarded-for chain
        # would otherwise count every shopper under its own address, and one
        # shopper's failed sign-ins would lock out the rest.
        def reject_invalid_buyer_ip
          return unless server_side_key_request? && request.headers[BUYER_IP_HEADER].present? && buyer_ip.nil?

          render_error(
            code: ErrorHandler::ERROR_CODES[:invalid_request],
            message: I18n.t('spree.api.errors.invalid_buyer_ip'),
            status: :bad_request
          )
        end

        def buyer_ip
          return @buyer_ip if defined?(@buyer_ip)

          @buyer_ip = parse_buyer_ip
        end

        def parse_buyer_ip
          return unless server_side_key_request?

          value = request.headers[BUYER_IP_HEADER].to_s.strip
          return unless value.match?(Resolv::IPv4::Regex) || value.match?(Resolv::IPv6::Regex)

          # +native+ folds ::ffff:203.0.113.7 into 203.0.113.7, so one shopper has one bucket.
          address = IPAddr.new(value).native
          address.to_s unless address.ipv6? && address.zone_id
        rescue IPAddr::Error
          nil
        end

        def buyer_named_request?
          buyer_ip.present?
        end

        def server_side_key_request?
          accepts_buyer_ip && !secret_key_request? && publishable_api_key.present? && publishable_api_key.server_side?
        end
      end
    end
  end
end
