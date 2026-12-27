# frozen_string_literal: true

require 'ssrf_filter'
require 'openssl'

module Spree
  module Webhooks
    class DeliverWebhook
      TIMEOUT = 30

      TIMEOUT_ERRORS = [Net::OpenTimeout, Net::ReadTimeout, Net::WriteTimeout].freeze

      # Failures on the receiving end: the endpoint refused, dropped or broke
      # the connection, its TLS handshake or session failed, its host does not
      # resolve, or it points at an address SsrfFilter blocks. These are the
      # endpoint's outcome, not a fault in Spree: they are recorded on the
      # delivery (where the merchant sees them, and auto-disable counts them)
      # and retried, but not reported to the error tracker.
      CONNECTION_ERRORS = [
        SocketError,
        EOFError,
        IOError,
        OpenSSL::SSL::SSLError,
        Errno::ECONNREFUSED,
        Errno::ECONNRESET,
        Errno::ECONNABORTED,
        Errno::EHOSTUNREACH,
        Errno::ENETUNREACH,
        Errno::ETIMEDOUT,
        Errno::EPIPE,
        Net::HTTPBadResponse,
        # Not SsrfFilter::Error as a whole: its CRLFInjection is raised for a
        # header Spree or a header decorator built, which is a fault to report.
        SsrfFilter::PrivateIPAddress,
        SsrfFilter::UnresolvedHostname,
        SsrfFilter::InvalidUriScheme,
        SsrfFilter::TooManyRedirects
      ].freeze

      def self.call(delivery:, secret_key:)
        new(delivery: delivery, secret_key: secret_key).call
      end

      # Callables invoked with (headers, delivery) before every webhook POST —
      # merge into the hash to add outbound headers (e.g. W3C trace context
      # propagation). Registrations live on a reloadable class: register from
      # a `config.to_prepare` block so they survive code reloads.
      #
      # @return [Array<#call>] the mutable decorator list
      def self.header_decorators
        @header_decorators ||= []
      end

      # @param delivery [Spree::WebhookDelivery] the pending delivery to send
      # @param secret_key [String] endpoint secret used to sign the payload
      def initialize(delivery:, secret_key:)
        @delivery = delivery
        @secret_key = secret_key
      end

      # Sends the webhook and records the outcome on the delivery. Transport
      # failures are captured on the record rather than raised, so a broken
      # endpoint never breaks the caller.
      #
      # @return [Spree::WebhookDelivery] the completed delivery
      def call
        ActiveSupport::Notifications.instrument(
          'deliver.spree_webhooks',
          event_name: @delivery.event_name,
          url_host: url_host
        ) do |payload|
          start_time = Process.clock_gettime(Process::CLOCK_MONOTONIC)

          # Only the request is covered by the endpoint-failure rescues, so a
          # socket or IO error raised while saving the outcome (the database,
          # the auto-disable mailer enqueue) is not mistaken for the endpoint's.
          response = begin
            make_request
          rescue *TIMEOUT_ERRORS => e
            next record_failure(payload, e, start_time, error_type: 'timeout')
          rescue *CONNECTION_ERRORS => e
            next record_failure(payload, e, start_time, error_type: 'connection_error')
          rescue StandardError => e
            # Anything else (a payload that cannot be built, a bug in a header
            # decorator) is a fault in Spree or the app, so it is reported.
            Rails.error.report(e, context: { webhook_delivery_id: @delivery.id, url: @delivery.url })
            next record_failure(payload, e, start_time, error_type: 'connection_error')
          end

          execution_time = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - start_time) * 1000).round
          payload[:response_code] = response.code.to_i
          @delivery.complete!(
            response_code: response.code.to_i,
            execution_time: execution_time,
            response_body: response.body.to_s.truncate(10_000)
          )
        end
      end

      private

      def record_failure(payload, error, start_time, error_type:)
        execution_time = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - start_time) * 1000).round
        payload[:error_type] = error_type
        # The message stays on the delivery only: some carry the full endpoint
        # URL (SsrfFilter's TooManyRedirects), credentials in it included.
        Rails.logger.warn("[Spree] Webhook delivery #{@delivery.id} to #{url_host} failed: #{error.class}")
        @delivery.complete!(
          execution_time: execution_time,
          error_type: error_type,
          request_errors: error.message
        )
      end

      def make_request
        headers = {
          'Content-Type' => 'application/json',
          'User-Agent' => 'Spree-Webhooks/1.0',
          'X-Spree-Webhook-Signature' => generate_signature,
          'X-Spree-Webhook-Timestamp' => webhook_timestamp.to_s,
          'X-Spree-Webhook-Event' => @delivery.event_name
        }
        self.class.header_decorators.each { |decorator| decorator.call(headers, @delivery) }

        body = payload_json
        http_options = { open_timeout: TIMEOUT, read_timeout: TIMEOUT, verify_mode: ssl_verify_mode }

        # SSRF protection is disabled in development so webhooks can reach
        # localhost / host.docker.internal (the storefront running on the host),
        # and for hosts the operator explicitly trusts
        # (Spree::Api::Config.webhooks_allowed_internal_hosts).
        if Rails.env.development? || Spree::WebhookEndpoint.allowed_internal_host?(@delivery.url)
          uri = URI.parse(@delivery.url)
          # No proxy, as SsrfFilter: an egress proxy from the environment would
          # carry this in-cluster (or localhost) request out of the network.
          http = Net::HTTP.new(uri.hostname, uri.port, nil)
          http.use_ssl = uri.scheme == 'https'
          http_options.each { |k, v| http.send(:"#{k}=", v) }

          request = Net::HTTP::Post.new(uri.request_uri)
          headers.each { |k, v| request[k] = v }
          request.body = body
          http.request(request)
        else
          SsrfFilter.post(@delivery.url, headers: headers, body: body, http_options: http_options)
        end
      end

      def generate_signature
        OpenSSL::HMAC.hexdigest('SHA256', @secret_key, "#{webhook_timestamp}.#{payload_json}")
      end

      # Memoized so the signature is computed over exactly the bytes sent.
      def payload_json
        @payload_json ||= @delivery.deliverable_payload.to_json
      end

      def webhook_timestamp
        @webhook_timestamp ||= Time.current.to_i
      end

      def url_host
        URI.parse(@delivery.url).host
      rescue URI::InvalidURIError
        nil
      end

      def ssl_verify_mode
        if Spree::Api::Config.webhooks_verify_ssl
          OpenSSL::SSL::VERIFY_PEER
        else
          Rails.logger.warn('[Spree] Webhook SSL verification is disabled. This is not recommended for production environments.')
          OpenSSL::SSL::VERIFY_NONE
        end
      end
    end
  end
end
