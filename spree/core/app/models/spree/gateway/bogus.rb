module Spree
  class Gateway::Bogus < Gateway
    self.accepts_money_amounts = true

    TEST_VISA = ['4111111111111111', '4012888888881881', '4222222222222']
    TEST_MC   = ['5500000000000004', '5555555555554444', '5105105105105100', '2223000010309703']
    TEST_AMEX = ['378282246310005', '371449635398431', '378734493671000', '340000000000009']
    TEST_DISC = ['6011000000000004', '6011111111111117', '6011000990139424']

    VALID_CCS = ['1', TEST_VISA, TEST_MC, TEST_AMEX, TEST_DISC].flatten

    # A card that fails authorize and purchase with the given general failure
    # kind, matched by its number or, for a saved card, its
    # gateway_payment_profile_id.
    FAILURE_KIND_CARDS = {
      declined: '4000000000000002',
      action_required: '4000002760003184',
      incorrect_details: '4000000000000127',
      source_invalid: '4000000000000069',
      fraud_suspected: '4100000000000019',
      processing_error: '4000000000000119'
    }.freeze

    BOGUS_CUSTOMER_PREFIX = 'BGS-CUS-'.freeze
    BOGUS_CARD_PREFIX = 'BGS-CARD-'.freeze

    attr_accessor :test

    preference :dummy_key, :string, default: 'PUBLICKEY123'
    preference :dummy_secret_key, :password, default: 'SECRETKEY123'
    # Answers captures, voids and refunds the way a provider that reports
    # their outcome by webhook does, so core can test that path without one.
    preference :requested_mode, :boolean, default: false

    def provider_class
      self.class
    end

    def show_in_admin?
      false
    end

    def create_profile(payment)
      return if payment.source.has_payment_profile?

      # simulate the storage of credit card profile using remote service
      if success = VALID_CCS.include?(payment.source.number)
        payment.source.update(gateway_customer_profile_id: generate_profile_id(success))
      end
    end

    def authorize(_money, credit_card, _options = {})
      failure_kind = failure_kind_for(credit_card)
      return forced_failure(failure_kind) if failure_kind

      profile_id = credit_card.gateway_customer_profile_id
      if VALID_CCS.include?(credit_card.number) || (profile_id&.starts_with?('BGS-'))
        Spree::PaymentResponse.new(true, 'Bogus Gateway: Forced success', {}, test: true, authorization: generate_authorization, avs_result: { code: 'D' })
      else
        forced_failure(:declined)
      end
    end

    def purchase(_money, credit_card, _options = {})
      failure_kind = failure_kind_for(credit_card)
      return forced_failure(failure_kind) if failure_kind

      profile_id = credit_card.gateway_customer_profile_id
      if VALID_CCS.include?(credit_card.number) || (profile_id&.starts_with?('BGS-'))
        Spree::PaymentResponse.new(true, 'Bogus Gateway: Forced success', {}, test: true, authorization: generate_authorization, avs_result: { code: 'M' })
      else
        forced_failure(:declined)
      end
    end

    # Refuses to refund a payment whose authorization starts with DECLINE-, so
    # a test can see a refund the provider turns down.
    def credit(_money, _credit_card, response_code, _options = {})
      if response_code.to_s.start_with?('DECLINE-')
        return Spree::PaymentResponse.new(false, 'Bogus Gateway: Refund declined', { message: 'Bogus Gateway: Refund declined' }, test: true)
      end

      if preferred_requested_mode
        return Spree::PaymentResponse.new(true, 'Bogus Gateway: Refund requested', {},
                                          test: true, requested: true, authorization: "BGS-refund-#{SecureRandom.hex(6)}")
      end

      Spree::PaymentResponse.new(true, 'Bogus Gateway: Forced success', {}, test: true, authorization: generate_authorization)
    end

    # Stands in for a provider holding a payment it has not authorised yet,
    # as Adyen does with one it only received: a payment so marked is not captured.
    def can_capture?(payment)
      !payment.metadata.to_h.key?('bogus_awaiting_authorization')
    end

    def capture(_money, authorization, _gateway_options)
      if authorization&.start_with?('BGS-')
        return Spree::PaymentResponse.new(true, 'Bogus Gateway: Forced success', {}, test: true) unless preferred_requested_mode

        Spree::PaymentResponse.new(true, 'Bogus Gateway: Capture requested', {},
                                   test: true, requested: true, reference: "BGS-capture-#{SecureRandom.hex(6)}")
      else
        Spree::PaymentResponse.new(false, 'Bogus Gateway: Forced failure', error: 'Bogus Gateway: Forced failure', test: true)
      end
    end

    def void(_response_code, _credit_card, _options = {})
      return Spree::PaymentResponse.new(true, 'Bogus Gateway: Void requested', {}, test: true, requested: true) if preferred_requested_mode

      Spree::PaymentResponse.new(true, 'Bogus Gateway: Forced success', {}, test: true, authorization: "void-#{generate_authorization}")
    end

    # Voids outright, so there is no captured charge for `refund:` to govern.
    # In requested mode only an uncaptured payment waits: a captured one has no
    # refund recorded for an outcome to settle.
    def cancel(_response_code, payment = nil, refund: true)
      if preferred_requested_mode && !payment&.completed?
        return Spree::PaymentResponse.new(true, 'Bogus Gateway: Cancel requested', {}, test: true, requested: true)
      end

      Spree::PaymentResponse.new(true, 'Bogus Gateway: Forced success', {}, test: true, authorization: generate_authorization)
    end

    # A made-up address, so the dashboard link can be tried without a provider.
    def gateway_dashboard_payment_url(payment)
      return if payment.transaction_id.blank?

      "https://dashboard.bogus.example/payments/#{payment.transaction_id}"
    end

    def unattended_payments_supported?
      true
    end

    def test?
      # Test mode is not really relevant with bogus gateway (no such thing as live server)
      true
    end

    def confirmation_required?
      true
    end

    def payment_profiles_supported?
      true
    end

    # The bogus provider account holds one saved Visa ending in 1111 for every
    # customer with an email, so saved-card linking can be tried without a
    # real provider. Its ids are `BGS-CUS-<id>` and `BGS-CARD-<id>`.
    def supports_saved_card_linking?
      true
    end

    def supports_saved_card_verification?
      true
    end

    # Customers are not store-owned, so the store is not needed here.
    def link_saved_cards(since: nil, after: nil, **)
      customers = Spree.customer_class.where.not(email: [nil, '']).order(:id)
      customers = customers.where(created_at: since..) if since
      customers = customers.where(Spree.customer_class.arel_table[:id].gt(after.delete_prefix(BOGUS_CUSTOMER_PREFIX).to_i)) if after
      customers.find_each { |customer| yield bogus_provider_customer(customer) }
    end

    def verify_saved_card(customer_profile_id:, payment_profile_id:)
      customer_id = customer_profile_id.to_s.delete_prefix(BOGUS_CUSTOMER_PREFIX)
      return unless payment_profile_id == "#{BOGUS_CARD_PREFIX}#{customer_id}"

      customer = Spree.customer_class.find_by(id: customer_id)
      bogus_provider_customer(customer).cards.first if customer&.email.present?
    end

    def payment_source_class
      CreditCard
    end

    def session_required?
      true
    end

    def payment_session_class
      PaymentSessions::Bogus
    end

    # Records +save_for_unattended_payments+ in the session's external data
    # when asked, so specs can see what core requested.
    def create_payment_session(order:, amount: nil, external_data: {}, save_for_unattended_payments: false)
      if save_for_unattended_payments
        raise Spree::Core::GatewayError, 'Bogus Gateway: a guest cannot save a source' if order.customer.blank?

        external_data = external_data.merge('save_for_unattended_payments' => true)
      end
      payment_session_class.create(
        owner: order,
        payment_method: self,
        amount: amount.presence || order.total_minus_store_credits,
        currency: order.currency,
        status: 'pending',
        external_id: "bogus_#{SecureRandom.hex(12)}",
        external_data: external_data.merge('client_secret' => "bogus_secret_#{SecureRandom.hex(8)}"),
        customer: order.customer
      )
    end

    def update_payment_session(payment_session:, amount: nil, external_data: {})
      attrs = {}
      attrs[:amount] = amount if amount.present?
      attrs[:external_data] = payment_session.external_data.merge(external_data) if external_data.present?
      payment_session.update(attrs)
    end

    def complete_payment_session(payment_session:, params: {})
      payment_session.complete
    end

    def cancel_payment_session(payment_session:)
      payment_session.cancel
    end

    def setup_session_supported?
      true
    end

    def payment_setup_session_class
      PaymentSetupSessions::Bogus
    end

    def create_payment_setup_session(customer:, external_data: {})
      payment_setup_session_class.create(
        customer: customer,
        payment_method: self,
        status: 'pending',
        external_id: "bogus_seti_#{SecureRandom.hex(12)}",
        external_client_secret: "bogus_seti_secret_#{SecureRandom.hex(8)}",
        external_data: external_data
      )
    end

    def complete_payment_setup_session(setup_session:, params: {})
      credit_card = CreditCard.create!(
        customer: setup_session.customer,
        payment_method: self,
        name: 'Bogus Card',
        last_digits: '4242',
        month: '12',
        year: 1.year.from_now.year.to_s,
        gateway_customer_profile_id: "BGS-#{Array.new(6) { rand(6) }.join}"
      )
      setup_session.update!(payment_source: credit_card)
      setup_session.complete
    end

    def actions
      %w(capture void credit)
    end

    # In requested mode, accepts a plain JSON outcome naming the action and the
    # record's reference, so specs and the dashboard's end-to-end test can
    # answer a requested capture, void or refund through the webhook endpoint:
    #   { "action": "capture_succeeded", "reference": "<capture event transaction id>" }
    #   { "action": "void_failed", "reference": "<payment response code>", "reason": "..." }
    #   { "action": "refund_succeeded", "reference": "<refund transaction id>" }
    def parse_webhook_event(raw_body, headers)
      return super unless preferred_requested_mode

      body = JSON.parse(raw_body)
      action = body['action'].to_s
      reference = body['reference'].to_s
      return if reference.blank? || Spree::Payments::HandleModificationWebhook::OUTCOME_RECORDS.keys.map(&:to_s).exclude?(action)

      metadata = body['reason'].present? ? { 'reason' => body['reason'].to_s } : {}
      { action: action.to_sym, reference: reference, metadata: metadata }
    rescue JSON::ParserError
      raise WebhookSignatureError
    end

    private

    def bogus_provider_customer(customer)
      profile_id = "#{BOGUS_CUSTOMER_PREFIX}#{customer.id}"
      card = Spree::PaymentMethods::ProviderCard.new(
        payment_profile_id: "#{BOGUS_CARD_PREFIX}#{customer.id}", customer_profile_id: profile_id,
        customer_email: customer.email, customer_created_at: bogus_provider_created_at(customer),
        brand: 'visa', last_digits: '1111', month: 12, year: Time.current.year + 3
      )
      Spree::PaymentMethods::ProviderCustomer.new(
        profile_id: profile_id, email: customer.email, created_at: bogus_provider_created_at(customer),
        default_payment_profile_id: card.payment_profile_id, cards: [card]
      )
    end

    # The provider account created each customer with their Spree account,
    # unless their metadata names another time in `bogus_provider_created_at`:
    # how specs model an account that signed up after the provider customer.
    def bogus_provider_created_at(customer)
      Time.zone.parse(customer.metadata.to_h['bogus_provider_created_at'].to_s) || customer.created_at
    end

    def failure_kind_for(credit_card)
      FAILURE_KIND_CARDS.key(credit_card.number) || FAILURE_KIND_CARDS.key(credit_card.gateway_payment_profile_id)
    end

    def forced_failure(failure_kind)
      Spree::PaymentResponse.new(false, 'Bogus Gateway: Forced failure', { message: 'Bogus Gateway: Forced failure' },
                                 test: true, failure_kind: failure_kind)
    end

    def generate_authorization
      "BGS-#{SecureRandom.hex(6)}"
    end

    def generate_profile_id(success)
      record = true
      prefix = success ? 'BGS' : 'FAIL'
      while record
        random = "#{prefix}-#{Array.new(6) { rand(6) }.join}"
        record = CreditCard.find_by(gateway_customer_profile_id: random)
      end
      random
    end

    def public_preference_keys
      [:dummy_key]
    end
  end
end
