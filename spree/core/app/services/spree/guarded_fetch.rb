# frozen_string_literal: true

require 'net/http'
require 'openssl'
require 'resolv'
require 'ssrf_filter'

module Spree
  # The only way Spree fetches from, or posts to, an address a caller
  # supplied, such as an AI agent's profile or its order webhook address.
  #
  # - `https` only, to a public address only. The name is resolved once and
  #   the connection is made to the address that was checked, so a name that
  #   changes its answer between the check and the connection cannot reach a
  #   private address.
  # - No redirect is followed: a redirect is a refusal.
  # - Every request has a time limit and a body size limit.
  # - A refused or failed request is a result, never an exception.
  #
  #   result = Spree::GuardedFetch.get(url, max_bytes: 128.kilobytes, cache_for: 5.minutes)
  #   result.success? # => true for a 2xx answer read within the limits
  module GuardedFetch
    # @!attribute status [Integer, nil] the HTTP status, when the server answered
    # @!attribute body [String, nil] the body, when it was read
    # @!attribute error [Symbol, nil] why the request was refused or failed:
    #   `:invalid_url`, `:scheme_not_allowed`, `:private_address`,
    #   `:unresolved_host`, `:redirect`, `:too_large`, `:timeout` or
    #   `:connection_failed`. A server's error status is not an error here:
    #   read it from `status`.
    Result = Data.define(:status, :body, :error) do
      def initialize(status: nil, body: nil, error: nil)
        super
      end

      def success?
        error.nil? && status.to_i.between?(200, 299)
      end
    end

    TIMEOUT = 10
    # Addresses tried for one name. Each connection attempt has its own
    # slice of the time limit, so a name with many addresses that never
    # answer cannot hold a request past it.
    MAX_ADDRESSES = 2
    # What is kept of a body a post receives. The rest is not read.
    POST_RESPONSE_LIMIT = 64.kilobytes
    CACHE_NAMESPACE = 'spree/guarded_fetch'

    class TooLarge < StandardError; end
    class DeadlineExceeded < StandardError; end
    class RedirectRefused < StandardError; end
    # Leaves Net::HTTP mid-body, which then closes the connection rather
    # than read the rest.
    class EnoughRead < StandardError; end
    # The connection failed after the answer began. Kept apart from the
    # errors SsrfFilter retries on the next address, which would send a post
    # twice.
    class ReadFailed < StandardError; end
    private_constant :TooLarge, :DeadlineExceeded, :RedirectRefused, :EnoughRead, :ReadFailed

    class << self
      # Seconds each request may take in all: looking the name up,
      # connecting, sending and reading.
      attr_writer :timeout

      def timeout
        @timeout || TIMEOUT
      end

      # @param url [String]
      # @param max_bytes [Integer] a longer body is refused as `:too_large`
      # @param cache_for [ActiveSupport::Duration, Integer, nil] keeps a
      #   successful result in `Rails.cache` this long
      # @param allow_internal [Boolean] gives the allowances a merchant's
      #   webhook endpoint has: in development any address, plain `http`
      #   included; elsewhere `https` to a host in
      #   `Spree::Api::Config.webhooks_allowed_internal_hosts`. Only for an
      #   address an admin set, never one a caller sent.
      # @return [Result]
      def get(url, max_bytes:, cache_for: nil, allow_internal: false)
        # Decided once, so the cache key and the connection agree, and
        # withdrawing a host stops serving what was fetched under it.
        internal = allow_internal && internal_allowed?(url)
        return perform(:get, url, max_bytes: max_bytes, internal: internal) unless cache_for

        key = [CACHE_NAMESPACE, Digest::SHA256.hexdigest(url.to_s), max_bytes, internal]
        cached = Rails.cache.read(key)
        return Result.new(**cached) if cached

        perform(:get, url, max_bytes: max_bytes, internal: internal).tap do |result|
          Rails.cache.write(key, result.to_h, expires_in: cache_for) if result.success?
        end
      end

      # Posts under the rules of {.get}. The answer's body is kept up to
      # {POST_RESPONSE_LIMIT} bytes and the rest is left unread, unless
      # `max_bytes` says how much of it is wanted.
      #
      # @param url [String]
      # @param body [String]
      # @param headers [Hash{String => String}]
      # @param max_bytes [Integer, nil] a longer answer is refused as
      #   `:too_large` instead of cut
      # @param allow_internal [Boolean] as for {.get}: only for an address an
      #   admin set, never an agent's order webhook
      # @return [Result]
      def post(url, body:, headers: {}, max_bytes: nil, allow_internal: false)
        internal = allow_internal && internal_allowed?(url)
        perform(:post, url, max_bytes: max_bytes || POST_RESPONSE_LIMIT, internal: internal, body: body, headers: headers,
                            truncate: max_bytes.nil?)
      end

      private

      def perform(verb, url, max_bytes:, internal: false, body: nil, headers: {}, truncate: false)
        uri = parse(url)
        return Result.new(error: :invalid_url) unless uri

        return Result.new(error: :scheme_not_allowed) unless uri.scheme == 'https' || (internal && Rails.env.development?)

        status = nil
        buffer = +''
        reader = lambda do |response|
          status = response.code.to_i
          raise RedirectRefused if status.between?(300, 399)

          read_within(response, buffer, max_bytes, truncate: truncate)
        rescue SystemCallError, IOError => e
          raise ReadFailed, e.message
        end

        request_headers = { 'User-Agent' => "Spree/#{Spree.version}" }.merge(headers.to_h)
        # One limit for the whole request, so a server that answers its
        # headers or body a byte at a time cannot hold the caller.
        Timeout.timeout(timeout, DeadlineExceeded) do
          if internal
            connect_directly(verb, uri, request_headers, body, &reader)
          else
            connect_guarded(verb, uri, request_headers, body, &reader)
          end
        end

        Result.new(status: status, body: buffer)
      rescue EnoughRead
        Result.new(status: status, body: buffer)
      rescue RedirectRefused
        Result.new(status: status, error: :redirect)
      rescue TooLarge
        Result.new(status: status, error: :too_large)
      rescue SsrfFilter::PrivateIPAddress
        Result.new(error: :private_address)
      rescue SsrfFilter::UnresolvedHostname, Resolv::ResolvError
        Result.new(error: :unresolved_host)
      rescue SsrfFilter::InvalidUriScheme
        Result.new(error: :scheme_not_allowed)
      rescue SsrfFilter::CRLFInjection, ArgumentError, URI::Error
        Result.new(error: :invalid_url)
      rescue DeadlineExceeded, Timeout::Error
        Result.new(status: status, error: :timeout)
      rescue ReadFailed, SsrfFilter::Error, SocketError, SystemCallError, IOError, OpenSSL::SSL::SSLError,
             Net::HTTPBadResponse, Net::ProtocolError, Zlib::Error
        Result.new(status: status, error: :connection_failed)
      end

      def parse(url)
        uri = URI.parse(url.to_s.strip)
        uri if uri.is_a?(URI::HTTP) && uri.host.present? && uri.userinfo.nil?
      end

      def internal_allowed?(url)
        Rails.env.development? || Spree::WebhookEndpoint.allowed_internal_host?(url)
      end

      # SsrfFilter resolves the name, refuses it when no address is public,
      # and connects to the public address it checked.
      def connect_guarded(verb, uri, headers, body, &)
        SsrfFilter.public_send(
          verb, uri.to_s,
          headers: headers,
          body: body,
          max_redirects: 0,
          allow_unfollowed_redirects: true,
          scheme_whitelist: %w[https],
          resolver: ->(hostname) { connectable_first(resolve(hostname)).first(MAX_ADDRESSES) },
          http_options: http_options,
          &
        )
      end

      # No proxy, as SsrfFilter: one from the environment would carry an
      # internal request out of the network.
      def connect_directly(verb, uri, headers, body, &reader)
        request = SsrfFilter::VERB_MAP.fetch(verb).new(uri)
        headers.each { |name, value| request[name] = value }
        request.body = body if body

        Net::HTTP.start(uri.hostname, uri.port, nil, use_ssl: uri.scheme == 'https', **http_options) do |http|
          http.request(request, &reader)
        end
      end

      # Looks the name up within a slice of the time limit. A literal address
      # is its own answer.
      def resolve(hostname)
        literal = literal_address(hostname)
        return [literal] if literal

        dns = Resolv::DNS.new.tap { |resolver| resolver.timeouts = step_timeout }
        Resolv.new([Resolv::Hosts.new, dns]).getaddresses(hostname).map { |address| IPAddr.new(address) }
      ensure
        dns&.close
      end

      # The cap counts addresses that can be connected to, so a name whose
      # first answers are private still reaches its public one. Only the
      # order changes here: SsrfFilter still refuses every unsafe address.
      def connectable_first(addresses)
        blocked = SsrfFilter::IPV4_BLACKLIST + SsrfFilter::IPV6_BLACKLIST
        addresses.partition { |ip| blocked.none? { |range| range.include?(ip) } }.flatten
      end

      def literal_address(hostname)
        IPAddr.new(hostname.to_s.delete_prefix('[').delete_suffix(']'))
      rescue IPAddr::Error
        nil
      end

      # Each step (the lookup, each connection attempt, each read) gets a
      # slice of the limit, so a second address can still be tried.
      def http_options
        { open_timeout: step_timeout, read_timeout: step_timeout, write_timeout: step_timeout, max_retries: 0 }
      end

      def step_timeout
        timeout.to_f / (MAX_ADDRESSES + 1)
      end

      # Reads the body as it arrives and stops at the limit, so a large or
      # endless answer is never held in memory. A declared length over the
      # limit is refused before any of it is read.
      def read_within(response, buffer, max_bytes, truncate:)
        raise TooLarge if !truncate && response['Content-Length'].to_i > max_bytes

        response.read_body do |chunk|
          if buffer.bytesize + chunk.bytesize > max_bytes
            raise TooLarge unless truncate

            buffer << chunk.byteslice(0, max_bytes - buffer.bytesize)
            raise EnoughRead
          end
          buffer << chunk
          # Full: a post stops here rather than wait for a byte it would drop.
          raise EnoughRead if truncate && buffer.bytesize == max_bytes
        end
      end
    end
  end
end
