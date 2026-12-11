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
    # Why a charge failed. Each general kind (the keys) says what to do next,
    # and a gateway gives it when it knows no more; each specific kind belongs
    # to one general kind:
    # - +:declined+ the bank refused this attempt; a later one may pass
    # - +:action_required+ the bank wants the buyer present (3-D Secure)
    # - +:incorrect_details+ the buyer gave wrong card details; the card works
    # - +:source_invalid+ the source can no longer be charged (expired,
    #   removed or blocked); retrying it is pointless
    # - +:fraud_suspected+ the bank or a risk check suspects fraud; never
    #   retried automatically
    # - +:processing_error+ the provider, the connection or the merchant's
    #   setup failed, not the buyer's card
    FAILURE_KIND_GROUPS = {
      declined: %i[insufficient_funds call_issuer transaction_limit_exceeded],
      action_required: %i[authentication_required authentication_failed],
      incorrect_details: %i[incorrect_cvc incorrect_postal_code incorrect_address incorrect_pin],
      source_invalid: %i[expired_card incorrect_number lost_or_stolen source_unsupported authorization_revoked],
      fraud_suspected: %i[card_testing risk_rule],
      processing_error: %i[
        issuer_unavailable provider_error payment_method_misconfigured provider_account_error
        test_mode_live_card amount_too_large amount_too_small currency_unsupported
      ]
    }.freeze

    GENERAL_FAILURE_KINDS = FAILURE_KIND_GROUPS.keys.freeze

    FAILURE_KINDS = FAILURE_KIND_GROUPS.flat_map { |general, specific| [general, *specific] }.freeze

    # @param value [Symbol, String, nil] a failure kind as a gateway gave it
    # @return [Symbol] that kind, or +:declined+ for a missing or unknown one,
    #   so a gateway's mistake still records the charge as failed
    def self.normalize_failure_kind(value)
      FAILURE_KINDS.find { |kind| kind.to_s == value.to_s } || :declined
    end

    # @param value [Symbol, String, nil] a failure kind
    # @return [Symbol] the general kind it belongs to, which says what to do
    #   next; +:declined+ for a missing or unknown one
    def self.general_failure_kind(value)
      kind = normalize_failure_kind(value)
      FAILURE_KIND_GROUPS.find { |general, specific| general == kind || specific.include?(kind) }.first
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

    # @return [String, nil] the provider's own code for why it refused, such as
    #   Stripe's decline code or Adyen's refusal reason code, kept for staff to look up
    attr_reader :reason_code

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
    # @option options [Symbol]  :failure_kind   one of {FAILURE_KINDS}, for a failed response:
    #   the most specific the gateway can name; anything else reads as +:declined+
    # @option options [String]  :reason_code    the provider's own code for a refusal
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
      @reason_code = options[:reason_code].to_s.presence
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
