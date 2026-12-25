module Spree
  module Api
    # Whether shoppers' AI agents can find the store: its storefront serves a
    # profile naming its own +/mcp+, and that address answers as the store's
    # MCP server does. Read from the storefront itself, so it holds whatever
    # serves the storefront.
    class AgentDiscovery
      PROFILE_PATH = '/.well-known/ucp'.freeze
      SERVICE = 'dev.ucp.shopping'.freeze
      MAX_BYTES = 256.kilobytes
      CACHE_FOR = 5.minutes

      # @!attribute problem [String, nil] the code of what is wrong, nil when agents can find the store
      # @!attribute checked_at [Time]
      Result = Data.define(:problem, :checked_at)

      # @param store [Spree::Store]
      # @return [String, nil] the address agents reach the store at, nil without a storefront URL
      def self.address(store)
        store.preferred_storefront_url.presence&.then { |url| "#{url.chomp('/')}/mcp" }
      end

      # @param store [Spree::Store] a store with a storefront URL
      def initialize(store)
        @store = store
        @address = self.class.address(store)
      end

      # @param refresh [Boolean] asks the storefront again instead of reading the kept answer
      # @return [Result]
      def check(refresh: false)
        attributes = Rails.cache.fetch(['spree/agent_discovery', @store.id, @address], expires_in: CACHE_FOR, force: refresh) do
          { problem: problem, checked_at: Time.current }
        end
        Result.new(**attributes)
      end

      private

      def problem
        profile = fetch(PROFILE_PATH)
        return moved?(profile) ? 'storefront_redirects' : 'storefront_unreachable' if profile.error == :redirect
        return 'storefront_unreachable' unless answered?(profile) && (profile.status == 404 || profile.status.between?(200, 299))

        mcp = fetch('/mcp')
        return 'storefront_unreachable' unless mcp.error == :redirect || answered?(mcp)
        return 'agent_routes_missing' unless mcp.status == 405
        # The storefront answers an empty 404 when its key is not server-side.
        # A 404 page means nothing serves the profile there.
        return profile.body == '' ? 'storefront_key_not_server_side' : 'agent_routes_missing' if profile.status == 404

        endpoints = profile_endpoints(profile.body)
        return 'agent_routes_missing' if endpoints.empty?

        'agent_address_mismatch' unless endpoints.include?(@address)
      end

      # An admin set this address, so it may be one the installation allows internally.
      def fetch(path)
        Spree::GuardedFetch.get("#{@address.delete_suffix('/mcp')}#{path}", max_bytes: MAX_BYTES, allow_internal: true)
      end

      # Whether the storefront sends the profile to the same path on another
      # address. Any other redirect, such as to a sign-in page, only keeps
      # agents out.
      def moved?(profile)
        requested = URI.join(@address, PROFILE_PATH)
        target = URI.join(requested, profile.location.to_s)
        target.is_a?(URI::HTTP) && target.path == PROFILE_PATH && target.origin != requested.origin
      rescue URI::Error
        false
      end

      def answered?(result)
        [nil, :too_large].include?(result.error) && result.status != 429 && result.status < 500
      end

      def profile_endpoints(body)
        services = JSON.parse(body.to_s).dig('ucp', 'services', SERVICE)
        Array.wrap(services).grep(Hash).filter_map do |service|
          service['endpoint'].to_s.chomp('/').presence if service['transport'] == 'mcp'
        end
      rescue JSON::ParserError, TypeError, NoMethodError, EncodingError
        []
      end
    end
  end
end
