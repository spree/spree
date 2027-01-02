module SpreeStripe
  # Stripe payment gateway built on the payment session API. Payment intents are
  # created and confirmed through sessions; core's payment lifecycle then drives
  # capture, refund and cancellation against the resulting intent.
  class Gateway < ::Spree::Gateway
    self.accepts_money_amounts = true

    include SpreeStripe::Gateway::PaymentSessions
    include SpreeStripe::Gateway::PaymentSetupSessions
    include SpreeStripe::Gateway::Webhooks
    include SpreeStripe::Gateway::Connect
    include SpreeStripe::Gateway::AgentPayments

    # Public by design — Stripe.js is initialised with it in the browser — so
    # it travels with the method to the storefront and is never masked.
    preference :publishable_key, :string
    preference :secret_key, :password

    # Written by CreateGatewayWebhooks, never by an operator.
    WEBHOOK_REGISTRATION_PREFERENCES = %i[
      webhook_endpoint_id
      webhook_signing_secret
      connect_webhook_endpoint_id
      connect_webhook_signing_secret
    ].freeze

    # Stripe's decline and error codes as the failure kinds they name
    # (Spree::PaymentResponse::FAILURE_KINDS). A decline code is read before
    # the error code it came with; any other code is recorded as declined.
    FAILURE_KINDS_BY_CODE = {
      'insufficient_funds' => :insufficient_funds,
      'call_issuer' => :call_issuer,
      'card_velocity_exceeded' => :transaction_limit_exceeded,
      'withdrawal_count_limit_exceeded' => :transaction_limit_exceeded,
      'card_decline_rate_limit_exceeded' => :transaction_limit_exceeded,

      'authentication_required' => :authentication_required,
      'authentication_not_handled' => :authentication_required,
      'payment_intent_authentication_failure' => :authentication_failed,
      'authentication_failure' => :authentication_failed,

      'incorrect_cvc' => :incorrect_cvc,
      'invalid_cvc' => :incorrect_cvc,
      'incorrect_zip' => :incorrect_postal_code,
      'incorrect_postal_code' => :incorrect_postal_code,
      'incorrect_address' => :incorrect_address,
      'incorrect_pin' => :incorrect_pin,
      'invalid_pin' => :incorrect_pin,
      'pin_try_exceeded' => :incorrect_pin,

      'expired_card' => :expired_card,
      'expired_payment_method' => :expired_card,
      'incorrect_number' => :incorrect_number,
      'invalid_number' => :incorrect_number,
      'lost_card' => :lost_or_stolen,
      'stolen_card' => :lost_or_stolen,
      'pickup_card' => :lost_or_stolen,
      'card_not_supported' => :source_unsupported,
      'recurring_not_supported_by_bank' => :source_unsupported,
      'revocation_of_authorization' => :authorization_revoked,
      'revocation_of_all_authorizations' => :authorization_revoked,
      'stop_payment_order' => :authorization_revoked,
      'debit_not_authorized' => :authorization_revoked,
      'invalid_expiry_month' => :source_invalid,
      'invalid_expiry_year' => :source_invalid,
      'restricted_card' => :source_invalid,
      'invalid_account' => :source_invalid,
      'new_account_information_available' => :source_invalid,
      'account_closed' => :source_invalid,

      'fraudulent' => :fraud_suspected,
      'merchant_blacklist' => :risk_rule,

      'processing_error' => :processing_error,
      'reenter_transaction' => :processing_error,
      'issuer_not_available' => :issuer_unavailable,
      'payment_method_not_available' => :provider_error,
      'payment_method_provider_timeout' => :provider_error,
      'rate_limit' => :provider_error,
      'lock_timeout' => :provider_error,
      'api_key_expired' => :payment_method_misconfigured,
      'secret_key_required' => :payment_method_misconfigured,
      'livemode_mismatch' => :payment_method_misconfigured,
      'account_invalid' => :payment_method_misconfigured,
      'testmode_charges_only' => :provider_account_error,
      'capability_not_active' => :provider_account_error,
      'charge_exceeds_source_limit' => :provider_account_error,
      'charge_exceeds_transaction_limit' => :provider_account_error,
      'test_mode_live_card' => :test_mode_live_card,
      'amount_too_large' => :amount_too_large,
      'amount_too_small' => :amount_too_small,
      'currency_not_supported' => :currency_unsupported,
      'payment_method_currency_mismatch' => :currency_unsupported
    }.freeze

    validates :preferred_secret_key, :preferred_publishable_key, presence: true
    validate :validate_secret_key, unless: -> { Rails.env.test? }, if: -> { preferred_secret_key.present? }
    # Stripe Connect pays sellers from the account that took the charge, and a
    # seller's connected account belongs to one platform account — so while
    # the store pays sellers through Connect, it runs one Stripe account.
    validate :single_account_while_paying_sellers,
             if: -> { active? && (new_record? || will_save_change_to_active? || will_save_change_to_store_id?) }

    before_save :move_publishable_key_out_of_secrets

    # Stores before 6.1 kept the publishable key with the secrets. Read from
    # there until the next save moves it across — through the stored value, so
    # the admin form shows it as well as the reader. A key cleared through
    # the preferences is left blank, so presence validation still refuses it.
    def stored_preference(name)
      return super unless name.to_sym == :publishable_key
      return super if @publishable_key_assigned

      super { nil }.presence || legacy_publishable_key || yield
    end

    def set_preference(name, value)
      @publishable_key_assigned = true if name.to_sym == :publishable_key
      super
    end

    def self.logo_url
      'https://spreecommerce.org/docs/images/integrations/logos/stripe.png'
    end

    def self.docs_url
      'https://spreecommerce.org/docs/integrations/payments/stripe'
    end

    def provider_class
      self.class
    end

    def default_name
      'Stripe'
    end

    def method_type
      'spree_stripe'
    end

    def payment_icon_name
      'stripe'
    end

    # A saved card is charged by confirming its intent off-session.
    def unattended_payments_supported?
      true
    end

    def payment_profiles_supported?
      true
    end

    # A declined intent stays open for the buyer's next attempt, which still
    # settles a failed session, so a decline is recorded as it arrives.
    def delay_session_failure_webhooks?
      false
    end

    # Whether this save changed the registration preferences and nothing else,
    # meaning it was registration storing its own result — which would
    # otherwise re-trigger it and enqueue a duplicate job. Read from the
    # change rather than a flag around the write: the job's row lock defers
    # this callback past the point any flag would be cleared.
    #
    # @return [Boolean]
    def only_webhook_registration_changed?
      return false if previously_new_record?

      changed = previously_changed_preference_names
      changed.any? && changed.all? { |key| WEBHOOK_REGISTRATION_PREFERENCES.include?(key) }
    end

    # Endpoints are registered per Stripe account, so a rotated key leaves the
    # stored ids and secrets pointing at endpoints the new account lacks.
    #
    # @return [Boolean]
    def stripe_secret_key_changed?
      # Preferences change from an empty hash on create, which would otherwise
      # read as every key having changed.
      return false if previously_new_record?

      saved_change_to_preferred_secret_key?
    end

    # Stripe shows test-mode payments only under its /test/ dashboard path.
    def gateway_dashboard_payment_url(payment)
      return if payment.transaction_id.blank?

      mode_path = stripe_test_mode? ? 'test/' : ''
      "https://dashboard.stripe.com/#{mode_path}payments/#{payment.transaction_id}"
    end

    # Called by core when a payment moves to pending. A storefront session already
    # confirmed the intent. An admin saved-card payment has none yet, so one is
    # created and then confirmed off-session.
    #
    # @param money [Spree::Money]
    # @param payment_source [Spree::PaymentSource, Spree::CreditCard]
    # @param gateway_options [Hash] Spree::Payment::GatewayOptions#to_hash
    # @return [Spree::PaymentResponse]
    def authorize(money, payment_source, gateway_options = {})
      handle_authorize_or_purchase(money, payment_source, gateway_options, capture: false)
    end

    # @see #authorize — a session's intent was confirmed by the shopper with
    #   the method's capture setting, so both resolve the same way for it. An
    #   admin saved-card charge holds the money for #authorize and takes it for
    #   #purchase, whatever the method's setting, so Spree records what Stripe did.
    def purchase(money, payment_source, gateway_options = {})
      handle_authorize_or_purchase(money, payment_source, gateway_options, capture: true)
    end

    def capture(money, payment_intent_id, _gateway_options = {})
      protect_from_error do
        stripe_payment_intent = retrieve_payment_intent(payment_intent_id)

        response = if payment_intent_requires_capture?(stripe_payment_intent)
                     capture_payment_intent(payment_intent_id, SpreeStripe::Units.to_stripe(money, money.currency))
                   elsif stripe_payment_intent.status == 'succeeded'
                     stripe_payment_intent
                   else
                     raise Spree::Core::GatewayError, "Payment intent status is #{stripe_payment_intent.status}"
                   end

        success(response.id, response)
      end
    end

    # Stripe can hold a refund, for example while the account's balance is
    # short, and settle it later: such a refund is answered +requested?+ and
    # its webhook completes or fails it.
    def credit(money, _source, payment_intent_id, gateway_options = {})
      protect_from_error do
        response = send_request do |opts|
          Stripe::Refund.create(
            {
              amount: SpreeStripe::Units.to_stripe(money, money.currency),
              payment_intent: payment_intent_id,
              metadata: {
                REFUND_METADATA_KEY => prefixed_id,
                REFUND_ID_METADATA_KEY => gateway_options[:originator].try(:prefixed_id)
              }.compact
            },
            opts
          )
        end

        case response.status
        when 'failed', 'canceled'
          reason = response.try(:failure_reason).presence
          failure(I18n.t('spree.stripe.errors.refund_not_completed', reason: reason || response.status), reason_code: reason)
        else
          success(response.id, response, requested: response.status.in?(%w[pending requires_action]))
        end
      end
    end

    # Voiding cancels the PaymentIntent, which Stripe refuses once it has
    # succeeded; a captured payment has to be refunded instead.
    def can_void?(payment)
      !payment.completed?
    end

    def void(response_code, _source, _gateway_options)
      return failure('Response code is blank') if response_code.blank?

      protect_from_error do
        response = cancel_payment_intent(response_code)
        success(response.id, response)
      end
    end

    # A completed payment can no longer be voided, so cancellation refunds it
    # instead — unless the operator asked to keep the money, in which case the
    # charge is left standing for them to refund deliberately. Refunds for a
    # fulfillment are skipped — the delivery cost is refunded as a whole
    # elsewhere.
    def cancel(payment_intent_id, payment = nil, refund: true)
      protect_from_error do
        if payment&.completed?
          return success(payment_intent_id, {}) unless refund

          amount = payment.credit_allowed
          return success(payment_intent_id, {}) if amount.zero?
          return success(payment_intent_id, {}) if payment.respond_to?(:for_shipment?) && payment.for_shipment?

          # One refund path for the whole system — Refunds::Create owns the
          # balance check, the credit, the compensation and the hooks. Store
          # passed explicitly: cancellation runs from jobs and webhooks where
          # Spree::Current.store is nil, and the bare reason lookup would mint
          # a storeless row.
          result = Spree.refund_create_workflow.call(
            payment: payment,
            reason: Spree::RefundReason.order_canceled_reason(payment.owner.store),
            refunder: payment.order.canceler
          )
          raise Spree::Core::GatewayError, result.error.value.to_s if result.failure?

          # Spree::Refund#response holds the `credit` response. The authorization
          # must stay the payment intent id, or the refund id would overwrite it.
          success(payment.response_code, result.value.response.params)
        else
          response = cancel_payment_intent(payment_intent_id)
          success(response.id, response)
        end
      end
    end

    # @param order [Spree::Cart, Spree::Order, nil]
    # @param customer [Spree::Customer, nil]
    # @return [Spree::GatewayCustomer, nil]
    def fetch_or_create_customer(order: nil, customer: nil)
      customer ||= order&.customer
      return nil if customer.blank?

      gateway_customers.find_by(customer: customer) || create_customer(order: order, customer: customer)
    end

    # @return [Spree::GatewayCustomer]
    def create_customer(order: nil, customer: nil)
      customer ||= order&.customer
      payload = build_customer_payload(order: order, customer: customer)
      response = send_request { |opts| Stripe::Customer.create(payload, opts) }

      gateway_customer = gateway_customers.build(customer: customer, profile_id: response.id)
      gateway_customer.save! if customer.present?
      gateway_customer
    end

    def update_customer(order: nil, customer: nil)
      customer ||= order&.customer
      return if customer.blank?

      gateway_customer = gateway_customers.find_by(customer: customer)
      return if gateway_customer.blank?

      payload = build_customer_payload(order: order, customer: customer)
      send_request { |opts| Stripe::Customer.update(gateway_customer.profile_id, payload, opts) }
    end

    def retrieve_charge(charge_id)
      send_request { |opts| Stripe::Charge.retrieve(charge_id, opts) }
    end

    def create_ephemeral_key(customer_profile_id)
      protect_from_error do
        response = send_request do |opts|
          Stripe::EphemeralKey.create({ customer: customer_profile_id }, opts.merge(stripe_version: Stripe.api_version))
        end

        success(response.secret, response)
      end
    end

    def create_setup_intent(customer_profile_id)
      protect_from_error do
        response = send_request do |opts|
          Stripe::SetupIntent.create({ customer: customer_profile_id, automatic_payment_methods: { enabled: true } }, opts)
        end

        success(response.client_secret, response)
      end
    end

    # Stripe reports each card check as pass, fail, unavailable or unchecked,
    # or null when it did not run (the default card form collects only the
    # postal code, so its street check is null). CreateSource keeps them in
    # the source's metadata; these tables turn them into the ActiveMerchant
    # AVS and CVV codes core's risk analysis reads.
    #
    # unavailable, unchecked and null all mean the issuer gave no answer, and
    # read as `nil` here. Rows are the street check, columns the postal code
    # check:
    #
    #                 postal pass   postal fail   postal not checked
    #   street pass       Y             A              B
    #   street fail       Z             N              N
    #   not checked       P             N              nil
    #
    # ActiveMerchant has no code for one part failing while the other was
    # not checked, so that reads as `N`: it is risky either way.
    # A, N and Z are risky; Y, B and P are not (`Spree::Payment::RISKY_AVS_CODES`).
    AVS_CODES = {
      'pass' => { 'pass' => 'Y', 'fail' => 'A', nil => 'B' },
      'fail' => { 'pass' => 'Z', 'fail' => 'N', nil => 'N' },
      nil => { 'pass' => 'P', 'fail' => 'N', nil => nil }
    }.freeze

    # A security code that was not checked is `nil`, not risky.
    CVV_CODES = { 'pass' => 'M', 'fail' => 'N' }.freeze

    # @param source [Spree::PaymentSource, Spree::CreditCard]
    # @return [Hash, nil]
    def risk_codes_for(source)
      return unless source.is_a?(Spree::CreditCard)

      checks = source.metadata[:checks]
      return if checks.blank?

      {
        avs_response: AVS_CODES.dig(check_outcome(checks[:address_line1_check]), check_outcome(checks[:address_postal_code_check])),
        cvv_response_code: CVV_CODES[checks[:cvc_check]]
      }
    end

    # @return [Boolean] whether the secret key is one of Stripe's test keys
    def stripe_test_mode?
      preferred_secret_key.to_s.match?(/\A(sk|rk)_test_/)
    end

    def api_options
      { api_key: preferred_secret_key }
    end

    def send_request
      yield(api_options)
    end

    private

    # pass or fail; anything else (unavailable, unchecked, null) is nil.
    def check_outcome(check)
      check if check.in?(%w[pass fail])
    end

    def handle_authorize_or_purchase(money, payment_source, gateway_options, capture:)
      merchant_initiated = gateway_options[:initiator] == :merchant

      # Scoped through this gateway's own payments — a cart-owned payment
      # (checkout is still in flight) has no order to join through, and the
      # payment method already belongs to exactly one store. Found by the
      # prefixed id: the derived `R1001-P1` number cannot be queried (its
      # column is NULL on 6.0 rows). The stored-number lookup remains only
      # for legacy rows and callers still passing pre-6.0 options.
      prefixed_id = gateway_options[:payment_prefixed_id]
      payment = prefixed_id.present? ? payments.find_by_prefix_id(prefixed_id) : nil

      if payment.blank?
        payment_number = gateway_options[:payment_id].presence || gateway_options[:order_id]
        return failure('Payment number is invalid') if payment_number.blank?

        payment = payments.find_by(number: payment_number)
      end
      return failure('Payment not found') if payment.blank?

      protect_from_error do
        # eg. payment created via admin
        retry_of_intent = payment.response_code.present?
        if !retry_of_intent && (refusal = saved_card_refusal(payment, payment_source))
          return failure(refusal, failure_kind: :source_invalid)
        end

        payment = ensure_payment_intent_exists_for_payment(payment, money, payment_source, manual_capture: (true unless capture))
        # A merchant charge needs a saved payment method; without one there is
        # nothing to charge, unless Stripe already accepted the intent.
        no_saved_source = merchant_initiated && payment_source&.gateway_payment_profile_id.blank?
        if payment.response_code.blank?
          return no_saved_source ? no_saved_source_failure : failure('Payment is missing a payment intent')
        end

        stripe_payment_intent = retrieve_payment_intent(payment.response_code)
        return accepted_intent_response(stripe_payment_intent, payment, money, capture) if payment_intent_accepted?(stripe_payment_intent)
        return no_saved_source_failure if no_saved_source

        # A declined charge keeps its intent, so a retry is checked here too.
        if retry_of_intent && (refusal = saved_card_refusal(payment, payment_source))
          return failure(refusal, failure_kind: :source_invalid)
        end

        align_capture_method(stripe_payment_intent, capture) if payment.payment_session.blank?
        response = confirm_payment_intent(
          stripe_payment_intent.id, **off_session_confirmation(payment, payment_source, merchant_initiated)
        )
        unconfirmed_intent_failure(response) || success(response.id, response)
      end
    rescue Spree::Core::GatewayError => error
      failure(error.message, failure_kind: failure_kind_for(error.cause), reason_code: failure_code_for(error.cause))
    end

    def public_preference_keys
      [:publishable_key]
    end

    def legacy_publishable_key
      (secret_preferences || {})['publishable_key'].presence
    end

    def move_publishable_key_out_of_secrets
      legacy = legacy_publishable_key
      return if legacy.nil?

      self.preferred_publishable_key = legacy if !@publishable_key_assigned && (preferences || {}).with_indifferent_access[:publishable_key].blank?
      self.secret_preferences = secret_preferences.except('publishable_key')
    end

    def single_account_while_paying_sellers
      return if store.nil? || store.payout_provider_class != SpreeStripe::PayoutProvider

      other = SpreeStripe::PayoutProvider.active_gateways(store).where.not(id: id).first
      return if other.nil?

      errors.add(:base, :single_account_while_paying_sellers,
                 message: I18n.t('spree.stripe.errors.single_account_while_paying_sellers', name: other.name))
    end

    def validate_secret_key
      Stripe::Refund.list({ limit: 0 }, api_options)
    rescue Stripe::AuthenticationError
      errors.add(:base, :secret_key_invalid, message: I18n.t('spree.stripe.errors.secret_key_invalid'))
    rescue Stripe::PermissionError => e
      return unless e.error&.code == 'secret_key_required'

      errors.add(:base, :publishable_key_provided,
                 message: I18n.t('spree.stripe.errors.publishable_key_provided'))
    rescue Stripe::StripeError
      errors.add(:base, :stripe_unavailable, message: I18n.t('spree.stripe.errors.stripe_unavailable'))
    end

    def build_customer_payload(order: nil, customer: nil)
      customer ||= order&.customer
      address = order&.bill_address || customer&.bill_address
      name = order&.name || customer&.full_name
      email = order&.email || customer&.email

      SpreeStripe::CustomerPresenter.new(name: name, email: email, address: address).call
    end

    def success(authorization, full_response, requested: false)
      Spree::PaymentResponse.new(true, nil, full_response.as_json, authorization: authorization, requested: requested)
    end

    # An intent Stripe already accepted, as through the session flow. A
    # purchase of an admin charge Stripe only holds takes the money.
    def accepted_intent_response(payment_intent, payment, money, capture)
      if capture && payment.payment_session.blank? && payment_intent_requires_capture?(payment_intent)
        captured = capture_payment_intent(payment_intent.id, SpreeStripe::Units.to_stripe(money, money.currency))
        return success(captured.id, captured)
      end

      success(payment_intent.id, payment_intent)
    end

    def no_saved_source_failure
      failure(I18n.t('spree.stripe.errors.no_saved_payment_method'), failure_kind: :source_invalid)
    end

    def failure(error = nil, failure_kind: nil, reason_code: nil)
      Spree::PaymentResponse.new(false, error, {}, failure_kind: failure_kind, reason_code: reason_code)
    end

    # Reads a raised Stripe error or an intent's +last_payment_error+, which
    # carry the same code, decline code and param.
    def failure_kind_for(error)
      details = error.is_a?(Stripe::StripeError) ? error.error : error
      code = error.try(:code).to_s
      saved_source_missing = code == 'resource_missing' &&
                             %w[payment_method customer].include?((error.try(:param) || details.try(:param)).to_s)
      return :source_invalid if saved_source_missing

      FAILURE_KINDS_BY_CODE[details.try(:decline_code).to_s] || FAILURE_KINDS_BY_CODE[code] || :declined
    end

    # Stripe's own code for a refusal: the issuer's decline code when it gave
    # one, which says more than the error code.
    def failure_code_for(error)
      details = error.is_a?(Stripe::StripeError) ? error.error : error
      details.try(:decline_code).presence || error.try(:code).presence
    end

    # Why an intent that did not charge failed: the buyer never finished
    # authenticating, or the reason its last attempt was refused.
    def intent_failure_kind(payment_intent)
      return :action_required if payment_intent.status == 'requires_action'
      # Nothing was refused: the charge never reached Stripe.
      return :provider_error if payment_intent.try(:last_payment_error).blank? && agent_payment?(payment_intent)

      failure_kind_for(payment_intent.try(:last_payment_error))
    end

    # Stripe's own words for the intent's last refused attempt, if it had one.
    def intent_failure_reason(payment_intent)
      payment_intent.try(:last_payment_error).try(:message).presence
    end

    def intent_failure_code(payment_intent)
      failure_code_for(payment_intent.try(:last_payment_error))
    end

    # The charge Stripe refused, which its dashboard opens. Not the intent's
    # id: a session's own payment is the one carrying that.
    def intent_failure_reference(payment_intent)
      charge = payment_intent.try(:last_payment_error).try(:charge)
      (charge.is_a?(String) ? charge : charge.try(:id)).presence
    end

    # A confirm that did not charge: still waiting on the buyer, or refused
    # without raising. A card charge still in flight counts as accepted, as
    # it always has.
    def unconfirmed_intent_failure(payment_intent)
      return if payment_intent_accepted?(payment_intent) || payment_intent.status == 'processing'
      if payment_intent.status == 'requires_action'
        return failure(I18n.t('spree.stripe.errors.authentication_required'), failure_kind: :action_required)
      end

      failure(intent_failure_reason(payment_intent) || I18n.t('spree.stripe.errors.payment_declined'),
              failure_kind: intent_failure_kind(payment_intent), reason_code: intent_failure_code(payment_intent))
    end

    def protect_from_error
      yield
    rescue Stripe::StripeError => e
      raise Spree::Core::GatewayError, e.message
    end

    # A saved card charged with no checkout session, as from the admin, is
    # checked again when it is charged, not only when the payment was added:
    # the order's customer can change, and the customer can remove the card,
    # in between. A session payment was chosen by the shopper, so it is not.
    # Without a session, a source with no saved Stripe payment method has
    # nothing to charge.
    def saved_card_refusal(payment, payment_source)
      source = payment_source || payment.source
      return if payment.payment_session.present?
      return if source&.gateway_payment_profile_id.present? && source.gateway_customer_profile_id.present? &&
                !source.try(:deleted?) && source.customer_id.present? &&
                source.customer_id == payment.owner&.customer_id

      I18n.t('spree.stripe.payment_errors.saved_payment_method_required')
    end

    # A declined admin charge keeps its intent, created for the verb of its
    # first attempt. A retry asking for the other one changes it before the
    # confirm, which Stripe allows until the intent is confirmed.
    def align_capture_method(payment_intent, capture)
      manual = payment_intent_manual_capture?(payment_intent)
      return if manual != capture

      send_request do |opts|
        Stripe::PaymentIntent.update(payment_intent.id, { capture_method: capture ? 'automatic' : MANUAL_CAPTURE_METHOD }, opts)
      end
    end

    # A saved card has no checkout session. Confirming it is the charge, and a
    # decline keeps the intent id so the next attempt confirms that same intent.
    # A session payment was confirmed by the shopper, so this sends nothing
    # unless the merchant initiates the charge.
    def off_session_confirmation(payment, payment_source, merchant_initiated)
      profile_id = payment_source&.gateway_payment_profile_id
      return {} if profile_id.blank?
      return {} if !merchant_initiated && payment.payment_session.present?

      { payment_method_id: profile_id, off_session: true }
    end
  end
end
