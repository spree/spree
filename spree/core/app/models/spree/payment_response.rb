module Spree
  # Lightweight value object representing a payment gateway response.
  #
  # This is Spree's native replacement for +ActiveMerchant::Billing::Response+.
  # It carries the same interface so existing payment method implementations
  # (Bogus, Check, StoreCredit, and third-party gateways) can return it without
  # any callers needing to change.
  #
  # @example Successful authorization
  #   Spree::PaymentResponse.new(true, 'Transaction approved', {},
  #     authorization: 'ch_abc123',
  #     avs_result:    { code: 'D' },
  #     cvv_result:    { code: 'M', message: 'Match' },
  #     test:          true)
  #
  # @example Failed charge
  #   Spree::PaymentResponse.new(false, 'Card declined', { message: 'Insufficient funds' })
  #
  class PaymentResponse
    # Why a charge failed, so a caller knows whether trying again helps:
    # - +:declined+ the bank refused this attempt; a later one may pass
    # - +:action_required+ the bank wants the buyer present (3-D Secure)
    # - +:source_invalid+ the saved source can no longer be charged (expired,
    #   removed or blocked); retrying it is pointless
    FAILURE_KINDS = %i[declined action_required source_invalid].freeze

    # @param value [Symbol, String, nil] a failure kind as a gateway gave it
    # @return [Symbol] that kind, or +:declined+ for a missing or unknown one,
    #   so a gateway's mistake still records the charge as failed
    def self.normalize_failure_kind(value)
      FAILURE_KINDS.find { |kind| kind.to_s == value.to_s } || :declined
    end

    # @return [HashWithIndifferentAccess] raw gateway params
    attr_reader :params

    # @return [String] human-readable result message
    attr_reader :message

    # @return [Boolean] whether the response came from a test/sandbox environment
    attr_reader :test

    # @return [String, nil] gateway authorization / transaction reference
    attr_reader :authorization

    # @return [Hash] AVS (Address Verification System) result with +"code"+ key
    attr_reader :avs_result

    # @return [Hash] CVV result with +"code"+ and +"message"+ keys
    attr_reader :cvv_result

    # @return [String, nil] the provider's id for a capture it accepted but has
    #   not answered yet; a capture's authorization becomes the payment's
    #   response_code, so it cannot travel there
    attr_reader :reference

    # @param success [Boolean] whether the gateway action succeeded
    # @param message [String]  human-readable result message
    # @param params  [Hash]    raw key/value pairs returned by the gateway
    # @param options [Hash]    additional metadata
    # @option options [String]  :authorization  gateway transaction reference
    # @option options [Hash]    :avs_result     must contain +:code+
    # @option options [Hash]    :cvv_result     may contain +:code+ and +:message+
    # @option options [Boolean] :test           sandbox/test flag
    # @option options [Boolean] :requested      the provider accepted the request and
    #   reports its outcome later, by webhook
    # @option options [String]  :reference      the provider's id for a requested capture
    # @option options [Boolean] :outcome_unknown a failure whose outcome the gateway does
    #   not know, as when the provider never answered: not a refusal
    # @option options [Symbol]  :failure_kind   one of {FAILURE_KINDS}, for a failed response;
    #   anything else reads as +:declined+
    def initialize(success, message, params = {}, options = {})
      @success = success
      @message = message
      @params = params.with_indifferent_access
      @test = options[:test] || false
      @authorization = options[:authorization]
      @requested = options[:requested] || false
      @reference = options[:reference]
      @outcome_unknown = options[:outcome_unknown] || false
      # Kept as a string so the response still loads with YAML.safe_load.
      @failure_kind = options[:failure_kind].to_s.presence
      @avs_result = options[:avs_result] ? { 'code' => options[:avs_result][:code] } : { 'code' => nil }
      @cvv_result = if options[:cvv_result]
                      { 'code' => options[:cvv_result][:code], 'message' => options[:cvv_result][:message] }
                    else
                      { 'code' => nil, 'message' => nil }
                    end
    end

    # @return [Boolean] whether the gateway action succeeded
    def success?
      @success
    end

    # Whether the provider accepted the request and will report its outcome by
    # webhook. Only a gateway that returns that outcome from
    # +parse_webhook_event+ may answer this.
    #
    # @return [Boolean]
    def requested?
      @requested
    end

    # Whether this failure leaves the outcome unknown, so it is not recorded
    # as the gateway's refusal.
    #
    # @return [Boolean]
    def outcome_unknown?
      @outcome_unknown
    end

    # @return [Symbol, nil] one of {FAILURE_KINDS} for a failed response,
    #   +:declined+ when the gateway did not say; nil for a successful one
    def failure_kind
      self.class.normalize_failure_kind(@failure_kind) unless success?
    end

    # @return [Boolean] whether the response came from a test/sandbox environment
    def test?
      @test
    end
  end
end
