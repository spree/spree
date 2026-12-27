module SpreeAdyen
  # Adyen gateway built on the payment session API: Adyen's Sessions flow with
  # Drop-in. A session payment's response code is always its Adyen session id,
  # the key core links a session to its payment by; the PSP reference Adyen
  # needs for a capture, cancel or refund lives in the payment's metadata. A
  # saved card charged with no session has the PSP reference as both.
  class Gateway < ::Spree::Gateway
    self.accepts_money_amounts = true

    include SpreeAdyen::Gateway::PaymentSessions
    include SpreeAdyen::Gateway::PaymentSetupSessions
    include SpreeAdyen::Gateway::SavedCardCharges
    include SpreeAdyen::Gateway::Webhooks

    # Typed by the operator.
    preference :api_key, :password
    preference :merchant_account, :string
    preference :test_mode, :boolean, default: true
    # Adyen's live Checkout endpoints need it; the Management API does not.
    preference :live_url_prefix, :string
    # On once Adyen Support has turned on automatic capture for the methods it
    # otherwise holds for a capture request, which no Adyen API reports.
    preference :held_methods_auto_captured, :boolean, default: false

    # Written by configuration after save, never by an operator.
    preference :client_key, :password, internal: true
    preference :hmac_key, :password, internal: true
    preference :previous_hmac_key, :password, internal: true
    preference :webhook_id, :string, internal: true

    # Explicit, instead of the library's 30 and 60 seconds; the read matches
    # PayPal's gateway.
    OPEN_TIMEOUT = 5
    READ_TIMEOUT = 30
    # A call that times out or gets a 5xx is retried this many times, with the
    # same idempotency key.
    RETRIES = 2
    CONNECTION_ERRORS = [Faraday::TimeoutError, Faraday::ConnectionFailed].freeze
    CREDENTIAL_PREFERENCES = %w[api_key merchant_account test_mode live_url_prefix].freeze
    # Adyen's documented shape: a random part and the company account name,
    # such as 1797a841fbb37ca7-AdyenDemo.
    LIVE_URL_PREFIX_FORMAT = /\A[a-z0-9]+-[A-Za-z0-9]+\z/

    validates :preferred_api_key, :preferred_merchant_account, presence: true
    validates :preferred_live_url_prefix, presence: true, unless: :preferred_test_mode
    # The library puts it in the live Checkout host name, so anything else
    # could send the API key to another host. Unused in test mode, where a
    # stale value must not block saving the gateway.
    validates :preferred_live_url_prefix, allow_blank: true, unless: :preferred_test_mode, format: {
      with: LIVE_URL_PREFIX_FORMAT, message: ->(*) { I18n.t('spree.adyen.errors.invalid_live_url_prefix') }
    }
    # Adyen is asked only about settings that are otherwise valid.
    validate :validate_credential, unless: -> { Rails.env.test? || errors.any? }, if: :credentials_changed?
    after_commit :configure_async, on: %i[create update]

    def self.logo_url
      'https://spreecommerce.org/docs/images/integrations/logos/adyen.png'
    end

    def self.docs_url
      'https://spreecommerce.org/docs/integrations/payments/adyen'
    end

    def provider_class
      self.class
    end

    def default_name
      'Adyen'
    end

    def method_type
      'spree_adyen'
    end

    def payment_icon_name
      'adyen'
    end

    def session_required?
      true
    end

    def payment_session_class
      Spree::PaymentSessions::Adyen
    end

    def payment_setup_session_class
      Spree::PaymentSetupSessions::Adyen
    end

    # Cards are saved under the customer's shopper reference, and core passes
    # the source to void and credit.
    def payment_profiles_supported?
      true
    end

    # Not offered for a currency missing from Adyen's currency table.
    def available_for_order?(order)
      super && SpreeAdyen::Amounts.supported?(order.currency)
    end

    # Adyen's Customer Area page for the payment's PSP reference.
    # A failed payment kept for an attempt refused at checkout carries its PSP
    # reference as its response code, where a session's payment names the session.
    def gateway_dashboard_payment_url(payment)
      psp_reference = payment.metadata['adyen_psp_reference'].presence ||
                      (payment.response_code.presence if payment.failed? && payment.payment_session.nil?)
      return if psp_reference.nil?

      "https://ca-#{environment}.adyen.com/ca/ca/accounts/showTx.shtml?pspReference=#{psp_reference}&txType=Payment"
    end

    # @return [String] 'test' or 'live'
    def environment
      preferred_test_mode ? 'test' : 'live'
    end

    # Called by core when a payment moves on. Adyen already holds a session
    # payment's authorisation, so that makes no call. A payment with no
    # session, as one staff add with a saved card, is charged with the card
    # Adyen stores, held for a capture request.
    #
    # @return [Spree::PaymentResponse] authorized by the session id, or by the
    #   PSP reference of a payment with no session
    def authorize(money, source, gateway_options = {})
      charge(money, source, gateway_options, capture: false)
    end

    # As #authorize, but Adyen takes the money of a payment with no session at once.
    #
    # @see #authorize
    def purchase(money, source, gateway_options = {})
      charge(money, source, gateway_options, capture: true)
    end

    # Requests a capture of the payment's PSP reference. Adyen answers by
    # webhook, so the payment waits until it does.
    #
    # @param money [Spree::Money]
    # @param session_id [String] the payment's response code
    # @return [Spree::PaymentResponse] requested, with the capture's own PSP reference
    def capture(money, session_id, _gateway_options = {})
      payment = payment_for(session_id)
      # A payment Adyen refused after receiving it keeps the mark, and core retries failed captures without asking can_capture?.
      raise Spree::Core::GatewayError, I18n.t('spree.adyen.errors.not_authorised') unless can_capture?(payment)

      psp_reference = psp_reference!(payment)
      body = { merchantAccount: preferred_merchant_account, amount: adyen_amount(money) }
      result = money_moving_call(payment, 'capture', answered_captures(payment)) do |client, headers, reference|
        client.checkout.modifications_api.capture_authorised_payment(body.merge(reference: reference), psp_reference, headers: headers)
      end

      success(session_id, requested: true, reference: result['pspReference'])
    end

    # Requests a cancel of the payment's authorisation, recording the cancel's
    # PSP reference so the next attempt gets a new idempotency key.
    #
    # @return [Spree::PaymentResponse] requested
    def void(session_id, _source = nil, _gateway_options = {})
      payment = payment_for(session_id)
      psp_reference = psp_reference!(payment)
      references = Array(payment.metadata['adyen_cancel_references'])
      result = money_moving_call(payment, 'cancel', references.size) do |client, headers, reference|
        client.checkout.modifications_api.cancel_authorised_payment_by_psp_reference(
          { merchantAccount: preferred_merchant_account, reference: reference }, psp_reference, headers: headers
        )
      end

      payment.update_columns(metadata: payment.metadata.merge('adyen_cancel_references' => references + [result['pspReference']]))
      success(session_id, requested: true)
    end

    # Requests a refund of the payment's PSP reference, keyed on the refund
    # rows the payment had before this one.
    #
    # @param options [Hash] carries the Spree::Refund as +originator+
    # @return [Spree::PaymentResponse] requested, authorized by the refund's PSP reference
    def credit(money, _source, session_id, options = {})
      payment = payment_for(session_id)
      refund = options[:originator]
      ensure_no_refund_unanswered!(payment, refund)
      # As with captures, only refunds Adyen answered carry its reference: a
      # refund core marked failed for an error Adyen never saw repeats the key.
      answered = payment.refunds.where.not(transaction_id: nil)
      earlier_refunds = refund.is_a?(Spree::Refund) ? answered.where(id: ...refund.id).count : answered.count
      psp_reference = psp_reference!(payment)
      body = { merchantAccount: preferred_merchant_account, amount: adyen_amount(money) }
      result = money_moving_call(payment, 'refund', earlier_refunds) do |client, headers, reference|
        client.checkout.modifications_api.refund_captured_payment(body.merge(reference: reference), psp_reference, headers: headers)
      end

      success(result['pspReference'], requested: true)
    rescue Spree::Core::AmbiguousGatewayError => e
      # Core keeps a refund whose outcome is unknown and never sends it again,
      # but Adyen may have taken its key. Counted like a refusal, so the next
      # refund on the payment moves to a fresh key instead of reusing this one
      # for a different amount. A failure to record that is reported, never
      # raised in place of the unknown outcome: core would read anything else
      # as a definite failure and release the refund's held amount.
      # A payment that was never found made no call, so there is nothing to count.
      if payment
        begin
          count_refusal(payment, 'refund')
        rescue StandardError => count_error
          Rails.error.report(count_error, handled: true, source: 'spree.adyen', context: { payment_id: payment.id, action: 'refund' })
        end
      end
      raise e
    end

    # A completed payment is refunded, unless the operator asked to keep the
    # money; anything else is voided.
    def cancel(session_id, payment = nil, refund: true)
      return void(session_id) unless payment&.completed?
      return success(session_id) unless refund

      amount = payment.credit_allowed
      return success(session_id) if amount.zero?
      return success(session_id) if payment.respond_to?(:for_shipment?) && payment.for_shipment?

      # Store passed explicitly: cancellation runs from jobs and webhooks where
      # Spree::Current.store is nil.
      result = Spree.refund_create_workflow.call(
        payment: payment,
        reason: Spree::RefundReason.order_canceled_reason(payment.owner.store),
        refunder: payment.order&.canceler
      )
      raise Spree::Core::GatewayError, result.error.value.to_s if result.failure?

      success(session_id, requested: true)
    end

    # Only for a session that did not ask Adyen to hold the money: Adyen
    # honours a session's manual capture even where it captures these itself.
    #
    # @param variant [String, nil] Adyen's payment method variant
    # @return [Boolean] whether Adyen keeps the money until Spree asks it to
    #   capture, on this merchant account
    def held_for_capture?(variant)
      !preferred_held_methods_auto_captured && SpreeAdyen::Variants.held_for_capture?(variant)
    end

    # A captured payment is refunded instead.
    def can_void?(payment)
      !payment.completed?
    end

    # Not while Adyen has only received the payment: there is no
    # authorisation to capture until its AUTHORISATION webhook arrives.
    def can_capture?(payment)
      !payment.metadata.to_h.key?(Spree::PaymentSessions::Adyen::AWAITING_AUTHORISATION)
    end

    # Deletes a card the customer removed in Spree from what Adyen stores for
    # them, so Drop-in stops offering it. A card Adyen no longer holds counts
    # as deleted.
    #
    # @param source [Spree::CreditCard] the removed card
    def remove_payment_source(source)
      return unless source.is_a?(Spree::CreditCard)
      return if source.gateway_payment_profile_id.blank? || source.gateway_customer_profile_id.blank?
      # The same card saved again, here or under another Adyen method on the account, still uses it.
      return if token_still_saved?(source)

      query = { shopperReference: source.gateway_customer_profile_id, merchantAccount: preferred_merchant_account }
      adyen_call(:delete_stored_payment_method) do |client|
        client.checkout.recurring_api.delete_token_for_stored_payment_details(source.gateway_payment_profile_id, query_params: query)
      end
    rescue StoredPaymentMethodMissing
      nil
    end

    # What is wrong with the credential, in words the operator can act on, or
    # nil when it reaches the merchant account with the roles the gem needs.
    #
    # @return [String, nil]
    def credential_problem
      merchants = adyen_call(:list_merchants) do |client|
        client.management.account_merchant_level_api.list_merchant_accounts(query_params: { pageSize: 100 })
      end
      reachable = Array(merchants['data']).pluck('id')
      unless reachable.include?(preferred_merchant_account)
        return I18n.t('spree.adyen.errors.merchant_account_unreachable', merchant_account: preferred_merchant_account)
      end

      adyen_call(:list_webhooks) do |client|
        client.management.webhooks_merchant_level_api.list_all_webhooks(preferred_merchant_account, query_params: { pageSize: 1 })
      end
      nil
    rescue CredentialRejected
      I18n.t('spree.adyen.errors.invalid_api_key')
    rescue RoleMissing
      I18n.t('spree.adyen.errors.role_missing')
    end

    # Adyen refused the API key.
    class CredentialRejected < Spree::Core::GatewayError; end
    # The API key lacks a role a call needs.
    class RoleMissing < Spree::Core::GatewayError; end
    # Adyen holds no stored payment method by that id for the shopper.
    class StoredPaymentMethodMissing < Spree::Core::GatewayError; end
    STORED_PAYMENT_METHOD_MISSING = '803'.freeze
    # Adyen is still working on an earlier request with the same idempotency
    # key: the outcome is unknown, so it is not a refusal.
    REQUEST_IN_PROGRESS = '704'.freeze

    # Calls Adyen through the library, retrying a timeout or a 5xx with the same
    # idempotency key. Logs status lines only: bodies carry names, emails and
    # addresses.
    #
    # @param operation [Symbol] named in the log line
    # @param money_moving [Boolean] a call still unanswered after its retries
    #   raises AmbiguousGatewayError, since Adyen may have acted on it
    # @yieldparam client [Adyen::Client]
    # @return [Hash] Adyen's answer, string keys
    def adyen_call(operation, money_moving: false)
      attempt = 0
      begin
        attempt += 1
        result = yield(adyen_client)
        log_status(operation, result.status)
        result.response.to_h.deep_stringify_keys
      rescue *CONNECTION_ERRORS, Adyen::ServerError => e
        log_status(operation, e.is_a?(Adyen::ServerError) ? e.code : e.class.name.demodulize)
        if attempt <= RETRIES
          wait_before_retry(attempt)
          retry
        end

        error_class = money_moving ? Spree::Core::AmbiguousGatewayError : Spree::Core::GatewayError
        raise error_class, I18n.t('spree.adyen.errors.no_answer', message: e.message.to_s.truncate(200))
      rescue Adyen::AdyenError => e
        log_status(operation, e.code)
        raise refusal(e)
      end
    end

    private

    def charge(money, source, gateway_options, capture:)
      payment = payment_from_options(gateway_options)
      return failure(I18n.t('spree.adyen.errors.session_required')) if payment.nil?
      # Adyen already holds the authorisation.
      return success(payment.response_code) if payment.payment_session.present?
      return charged_answer(payment, money, purchase: capture) if charged_without_session?(payment)

      charge_saved_card(payment, money, source, capture: capture)
    end

    # Captures Adyen answered carry its reference. A capture core marked failed
    # for an error Adyen never saw, such as a rejected credential, carries none
    # and is not counted, so the next attempt repeats the key of a capture
    # whose outcome is still unknown; one Adyen refused is counted as a refusal.
    def answered_captures(payment)
      payment.capture_events.where.not(transaction_id: nil).count
    end

    # Preferences are serialized, so the methods on the same account are matched in Ruby.
    def token_still_saved?(source)
      same_account = SpreeAdyen::Gateway.all.select do |gateway|
        gateway.preferred_merchant_account == preferred_merchant_account && gateway.preferred_test_mode == preferred_test_mode
      end

      Spree::CreditCard.where(payment_method_id: same_account.map(&:id)).where.not(id: source.id).exists?(
        gateway_customer_profile_id: source.gateway_customer_profile_id,
        gateway_payment_profile_id: source.gateway_payment_profile_id
      )
    end

    # Configured when the method is created and whenever the credential or the
    # merchant account changes. Not when configuration itself stores what it wrote.
    def configure_async
      return unless previously_new_record? || CREDENTIAL_PREFERENCES.any? { |key| public_send(:"saved_change_to_preferred_#{key}?") }

      SpreeAdyen::ConfigureJob.perform_later(id)
    end

    def credentials_changed?
      return false if preferred_api_key.blank? || preferred_merchant_account.blank?

      new_record? || CREDENTIAL_PREFERENCES.any? { |key| public_send(:"preferred_#{key}_changed?") }
    end

    def validate_credential
      problem = credential_problem
      errors.add(:base, problem) if problem
    rescue Spree::Core::GatewayError => e
      errors.add(:base, e.message)
    end

    def adyen_client
      Adyen::Client.new(
        api_key: preferred_api_key,
        env: preferred_test_mode ? :test : :live,
        live_url_prefix: preferred_live_url_prefix.presence,
        connection_options: Faraday::ConnectionOptions.new(
          request: Faraday::RequestOptions.new(open_timeout: OPEN_TIMEOUT, timeout: READ_TIMEOUT)
        )
      )
    end

    def wait_before_retry(attempt)
      sleep(0.5 * (2**(attempt - 1)))
    end

    def log_status(operation, status)
      Rails.logger.info("[spree_adyen] #{operation} #{status}")
    end

    # Adyen's own error code and message, never the library's summary.
    def refusal(error)
      body = begin
        error.response.is_a?(String) ? JSON.parse(error.response) : error.response.to_h
      rescue JSON::ParserError
        {}
      end
      message = body['message'].presence || body['detail'].presence || error.msg.to_s
      code = body['errorCode'].presence
      text = I18n.t('spree.adyen.errors.refused', message: [message, code && "(#{code})"].compact.join(' '))

      return StoredPaymentMethodMissing.new(text) if code == STORED_PAYMENT_METHOD_MISSING
      return Spree::Core::AmbiguousGatewayError.new(text) if code == REQUEST_IN_PROGRESS

      case error
      when Adyen::AuthenticationError then CredentialRejected.new(text)
      when Adyen::PermissionError then RoleMissing.new(text)
      else Spree::Core::GatewayError.new(text)
      end
    end

    # The payment a session id names, among this method's own.
    def payment_for(session_id)
      # A payment core split off a partial capture has no session, and so no
      # PSP reference to ask Adyen about.
      raise Spree::Core::GatewayError, I18n.t('spree.adyen.errors.psp_reference_missing') if session_id.blank?

      payments.find_by!(response_code: session_id)
    rescue ActiveRecord::RecordNotFound
      raise Spree::Core::GatewayError, I18n.t('spree.adyen.errors.payment_not_found')
    end

    def payment_from_options(gateway_options)
      prefixed_id = gateway_options[:payment_prefixed_id].presence
      payments.find_by_prefix_id(prefixed_id) if prefixed_id
    end

    def psp_reference!(payment)
      payment.metadata['adyen_psp_reference'].presence ||
        raise(Spree::Core::GatewayError, I18n.t('spree.adyen.errors.psp_reference_missing'))
    end

    def adyen_amount(money)
      SpreeAdyen::Amounts.to_adyen_amount(money.to_d, money.currency.iso_code)
    end

    # A capture, cancel or refund keyed from Spree records, so the key repeats
    # only while the previous attempt's outcome is unknown and stays under
    # Adyen's 64 characters. Adyen answers a repeated key with its first answer
    # for days, so an attempt it refused is counted on the payment: the next
    # one gets a new key instead of the old refusal.
    #
    # The request's reference is the key behind the order number, so staff
    # find Spree's requests in the Customer Area, as with 5.x.
    #
    # @param attempt [Integer] the records the earlier answered attempts left
    # @yieldparam reference [String] for the request body's +reference+
    def money_moving_call(payment, action, attempt)
      refusals = payment.metadata.dig('adyen_refusals', action).to_i
      key = "spree-#{payment.prefixed_id}-#{action}-#{attempt + refusals}"
      reference = [payment.owner&.number, key].compact.join('-')
      adyen_call(action.to_sym, money_moving: true) { |client| yield(client, { 'Idempotency-Key' => key }, reference) }
    # A rejected credential or a missing role turns the request away before
    # Adyen acts on it, so it says nothing of an earlier attempt with this key
    # and is not counted either.
    rescue Spree::Core::AmbiguousGatewayError, CredentialRejected, RoleMissing
      raise
    rescue Spree::Core::GatewayError
      count_refusal(payment, action)
      raise
    end

    # A refund sent to Adyen and never answered stays requested with no
    # reference. Another refund on the payment is refused until staff settle
    # it: Adyen may have paid it, a resubmission of the same amount would pay
    # it again under a fresh key, and if its count was never recorded the next
    # refund would reuse its key and be handed its answer. Refused before any
    # call, so nothing is sent and no refusal is counted.
    def ensure_no_refund_unanswered!(payment, refund)
      unanswered = payment.refunds.where(status: 'requested', transaction_id: nil)
      unanswered = unanswered.where.not(id: refund.id) if refund.is_a?(Spree::Refund)
      return unless unanswered.exists?

      raise Spree::Core::GatewayError, I18n.t('spree.adyen.errors.refund_unanswered')
    end

    # Read and written under the payment's row lock: the copy loaded when the
    # call began can be stale after its retries, and writing it back would drop
    # a count another refund recorded meanwhile, handing a later call that
    # refund's key.
    def count_refusal(payment, action)
      payment.with_lock do
        counted = (payment.metadata['adyen_refusals'] || {}).merge(action => payment.metadata.dig('adyen_refusals', action).to_i + 1)
        payment.update_columns(metadata: payment.metadata.merge('adyen_refusals' => counted))
      end
    end

    def success(authorization, requested: false, reference: nil, risk_codes: {})
      Spree::PaymentResponse.new(true, 'Adyen accepted the request', {},
                                 authorization: authorization, requested: requested, reference: reference,
                                 test: preferred_test_mode,
                                 avs_result: { code: risk_codes[:avs_response] },
                                 cvv_result: { code: risk_codes[:cvv_response_code], message: risk_codes[:cvv_response_message] })
    end

    def failure(message, outcome_unknown: false, failure_kind: nil, reason_code: nil)
      Spree::PaymentResponse.new(false, message, {}, outcome_unknown: outcome_unknown, failure_kind: failure_kind,
                                                     reason_code: reason_code)
    end
  end
end
