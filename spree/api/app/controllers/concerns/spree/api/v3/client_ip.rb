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

        private

        # The shopper's address from X-Spree-Buyer-IP when a server-side key
        # sent exactly one valid IPv4 or IPv6 address, otherwise the address
        # Rails resolved for the connection.
        #
        # @return [String]
        def client_ip
          @client_ip ||= buyer_ip || request.remote_ip
        end

        # True for a server-side key's request that names no shopper: a cached
        # catalog read, a sitemap or a build step. Those all come from the
        # storefront's servers, so they share one bucket per key.
        def server_side_request_without_buyer?
          server_side_key_request? && request.headers[BUYER_IP_HEADER].blank?
        end

        def buyer_ip
          return unless server_side_key_request?

          value = request.headers[BUYER_IP_HEADER].to_s.strip
          return unless value.match?(Resolv::IPv4::Regex) || value.match?(Resolv::IPv6::Regex)

          # +native+ folds ::ffff:203.0.113.7 into 203.0.113.7, so one shopper has one bucket.
          address = IPAddr.new(value).native
          address.to_s unless address.ipv6? && address.zone_id
        rescue IPAddr::Error
          nil
        end

        def server_side_key_request?
          accepts_buyer_ip && !secret_key_request? && publishable_api_key.present? && publishable_api_key.server_side?
        end
      end
    end
  end
end
