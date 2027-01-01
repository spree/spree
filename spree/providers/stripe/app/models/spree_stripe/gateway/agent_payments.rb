module SpreeStripe
  class Gateway < ::Spree::Gateway
    # Payments made inside a shopper's AI agent, through Stripe's Universal
    # Commerce Protocol handler
    # (https://docs.stripe.com/agentic-commerce/protocols/ucp/stripe-payments-handler).
    #
    # The agent sends a shared payment token for a card or Link, or an Apple
    # Pay token. Each pays once, so the intent is confirmed on the server and its
    # source is never saved.
    module AgentPayments
      extend ActiveSupport::Concern

      HANDLER_NAME = 'com.stripe.payments'.freeze
      HANDLER_VERSION = '2026-06-25'.freeze
      HANDLER_SPEC = 'https://docs.stripe.com/agentic-commerce/protocols/ucp/stripe-payments-handler'.freeze
      HANDLER_SCHEMA = "https://ucp.stripe.com/payments/#{HANDLER_VERSION}/schema.json".freeze

      # Shared payment tokens and profiles are in preview, each documented
      # under its own API version.
      SHARED_PAYMENT_API_VERSION = '2026-09-30.preview'.freeze
      PROFILE_API_VERSION = '2026-12-16.preview'.freeze

      # Where Stripe lets a seller take shared payment tokens
      # (https://docs.stripe.com/agentic-commerce/concepts/shared-payment-tokens).
      AGENT_PAYMENT_COUNTRIES = %w[
        AT BE BG CA CH CY CZ DE DK EE ES FI FR GB GI GR HR HU IE IT LI LT LU LV MT NL NO PL PT RO SE SI SK US
      ].freeze

      PROFILES_URL = 'https://dashboard.stripe.com/profiles'.freeze
      AGENTS_URL = 'https://dashboard.stripe.com/agentic-commerce'.freeze
      COUNTRIES_URL = 'https://docs.stripe.com/agentic-commerce/concepts/shared-payment-tokens'.freeze
      APPLE_PAY_URL = 'https://dashboard.stripe.com/settings/ios_certificates'.freeze

      # Marks the intents this module creates with their payment method's id, to
      # tell them from a storefront's and from another store's on the account.
      AGENT_PAYMENT_METADATA_KEY = 'spree_agent_payment'.freeze

      # Names the cart such an intent pays for, so its webhook can record a
      # charge whose request died. Signed, because another installation on the
      # same Stripe account can have a payment method and a cart with the same ids.
      AGENT_PAYMENT_CART_METADATA_KEY = 'spree_cart'.freeze
      AGENT_PAYMENT_CART_PURPOSE = 'spree_stripe_agent_payment'.freeze
      # Which token the cart had when it was charged. A cart whose token was
      # replaced since belongs to another buyer.
      AGENT_PAYMENT_CART_TOKEN_METADATA_KEY = 'spree_cart_token'.freeze

      # One dollar, which Stripe takes on every account's test mode.
      TEST_PAYMENT = { amount: 100, currency: 'usd' }.freeze

      included do
        # Read from Stripe when agent payments are turned on, never typed in.
        preference :agent_profile_id, :string, internal: true
        preference :apple_pay_merchant_identifiers, :array, of: :string, default: []

        before_save :refresh_agent_profile, if: :agent_profile_outdated?
      end

      def agent_payments_supported?
        true
      end

      # @return [Array<Spree::AgentPayments::Handler>] empty until the
      #   account's Stripe profile has been read
      def agent_payment_handlers
        profile_id = preferred_agent_profile_id
        return [] if profile_id.blank?

        [
          Spree::AgentPayments::Handler.new(
            name: HANDLER_NAME,
            id: Spree::AgentPayments::Handler.id_for('stripe', self),
            version: HANDLER_VERSION,
            spec: HANDLER_SPEC,
            schema: HANDLER_SCHEMA,
            config: { environment: stripe_test_mode? ? 'testmode' : 'livemode', business_profile: profile_id },
            instruments: agent_instruments(profile_id)
          )
        ]
      end

      # @return [Array<Spree::AgentPayments::Requirement>]
      def agent_payment_requirements
        [profile_requirement, country_requirement, agents_requirement, apple_pay_requirement]
      end

      # Authorizes a small amount with a test token, then releases it.
      #
      # @return [Spree::AgentPayments::TestPayment]
      def test_agent_payment
        unless stripe_test_mode?
          return Spree::AgentPayments::TestPayment.new(status: 'unsupported', message: I18n.t('spree.stripe.agent_payments.test_mode_only'))
        end

        protect_from_error do
          payment_intent = authorize_test_payment
          authorized = payment_intent_requires_capture?(payment_intent)
          cancel_payment_intent(payment_intent.id)
          next Spree::AgentPayments::TestPayment.new(status: 'succeeded') if authorized

          Spree::AgentPayments::TestPayment.new(
            status: 'failed', message: I18n.t('spree.stripe.agent_payments.test_not_authorized', status: payment_intent.status)
          )
        end
      end

      # Whether an agent's payment was made for a cart that another buyer holds
      # by now, going by Stripe's record, which no buyer can write to.
      #
      # @param payment_intent [Stripe::PaymentIntent]
      # @param owner [Spree::Cart, Spree::Order] an order keeps its cart's token
      # @return [Boolean]
      def agent_payment_cart_replaced?(payment_intent, owner)
        return false unless agent_payment?(payment_intent)

        charged_token = payment_intent.metadata[AGENT_PAYMENT_CART_TOKEN_METADATA_KEY]
        charged_token.present? && charged_token != cart_token_digest(owner)
      end

      private

      # Opens a session already charged with the agent's instrument. Its
      # status, once completed, tells the outcomes apart:
      #
      # - +completed+: paid or authorized;
      # - +processing+: Stripe accepted the payment and has not settled it;
      # - +pending+: the buyer has to act, such as 3D Secure, which only the
      #   store's own checkout can offer;
      # - +failed+: declined.
      #
      # A token Stripe will not charge at all, such as an expired one, answers
      # an unsaved session with Stripe's reason.
      #
      # The session is saved against an unconfirmed intent before the charge.
      # Once Stripe may have taken the money nothing is raised, so the session
      # is there for the next attempt to find. The API saves it inside the
      # cart's lock, so a request that dies loses it: the idempotency keys then
      # make a repeated call find the first charge instead of making a second,
      # and Stripe's webhook records the charge when nobody calls again.
      def create_agent_payment_session(order, total, stripe_amount, instrument)
        idempotency_key = agent_charge_idempotency_key(order, instrument)
        payment_method_data = agent_payment_method_data(instrument, idempotency_key)
        open_sessions = replaceable_sessions(order)
        payment_intent = create_agent_payment_intent(stripe_amount, order, idempotency_key)
        # The new intent is not discarded when this fails: nobody else can pay
        # it, and a repeated call is answered with it again.
        replace_open_sessions(open_sessions)

        payment_session = payment_session_class.create!(
          owner: order, payment_method: self, amount: total, currency: order.currency, status: 'pending',
          external_id: payment_intent.id, customer: order.customer, external_data: {}
        )
        charge_agent_session(payment_session, payment_method_data, idempotency_key)
      rescue Stripe::InvalidRequestError, Stripe::CardError => e
        raise Spree::Core::GatewayError, e.message unless payment_method_data.nil?

        # The Apple Pay token could not be read, or its card was refused. One
        # that already paid is refused too: then this raises that a payment is
        # in progress, so the agent does not ask for another card.
        replaceable_sessions(order)
        rejected_payment_session(order, total, message: e.message)
      rescue Stripe::StripeError => e
        raise Spree::Core::GatewayError, e.message
      end

      def create_agent_payment_intent(stripe_amount, order, idempotency_key)
        payload = payment_intent_payload(stripe_amount, order)
        payload[:metadata] = payload[:metadata].merge(
          AGENT_PAYMENT_METADATA_KEY => prefixed_id,
          # Without an expiry it is the same on every call, as an idempotency key requires.
          AGENT_PAYMENT_CART_METADATA_KEY => order.to_signed_global_id(for: AGENT_PAYMENT_CART_PURPOSE, expires_in: nil).to_s,
          AGENT_PAYMENT_CART_TOKEN_METADATA_KEY => cart_token_digest(order)
        )
        # Nobody is here to follow a redirect.
        payload[:automatic_payment_methods] = { enabled: true, allow_redirects: 'never' }

        send_request { |opts| Stripe::PaymentIntent.create(payload, opts.merge(idempotency_key: idempotency_key)) }
      end

      # @return [Spree::PaymentSessions::Stripe] unsaved, carrying the refusal,
      #   when Stripe will not charge the token at all
      # @raise [Stripe::StripeError] when the key may not charge it
      def charge_agent_session(payment_session, payment_method_data, idempotency_key)
        payment_intent = send_request do |opts|
          Stripe::PaymentIntent.confirm(payment_session.external_id, { payment_method_data: payment_method_data },
                                        opts.merge(stripe_version: SHARED_PAYMENT_API_VERSION, idempotency_key: "#{idempotency_key}-confirm"))
        end
        # Accepted money holds the cart as it was charged until the session
        # completes, which happens in a later call.
        payment_session.process if payment_intent_in_progress?(payment_intent)
        payment_session
      rescue Stripe::CardError => e
        payment_intent = e.error.try(:payment_intent)
        fail_session(payment_session, payment_intent) if payment_intent
        payment_session
      rescue Stripe::InvalidRequestError => e
        discard_payment_intent(payment_session.external_id)
        payment_session.cancel
        rejected_payment_session(payment_session.owner, payment_session.amount, message: e.message)
      rescue Stripe::AuthenticationError, Stripe::PermissionError
        # Turned away before the token was tried, so no money moved.
        raise
      rescue Stripe::StripeError => e
        # The money may have moved, so the cart is held until Stripe says what
        # happened. The job asks when the agent does not, or the cart of a
        # charge that never reached Stripe would stay held.
        Rails.error.report(e, handled: true, context: { payment_session_id: payment_session.id }, source: 'spree_stripe')
        # Queued first: a queue that is down then undoes the request, which the
        # webhook recovers, rather than leaving a cart held with no job to free it.
        queued = SpreeStripe::SettleAgentPaymentJob.set(wait: 1.minute).perform_later(payment_session.id)
        # Active Job answers false, rather than raising, for some queue failures.
        raise ActiveJob::EnqueueError, "Could not queue the settlement of payment session #{payment_session.id}" unless queued

        payment_session.process
        payment_session
      end

      # Records an agent's charge whose request died before its session was
      # saved. The request holds the cart's lock until it saves the session or
      # dies, so once the lock is free a missing session stays missing.
      #
      # @param payment_intent [Stripe::StripeObject] the webhook event's copy
      # @return [Spree::PaymentSessions::Stripe, nil] nil when it is not this
      #   installation's, its cart is gone, or its money has gone back, even in part
      # @raise [Spree::PaymentMethod::WebhookSessionPendingError] when the
      #   cart is not named, stays locked or cannot be read, or Stripe cannot
      #   be asked
      def recover_agent_payment_session(payment_intent)
        signed_cart = payment_intent.metadata[AGENT_PAYMENT_CART_METADATA_KEY]
        raise Spree::PaymentMethod::WebhookSessionPendingError if signed_cart.blank?

        cart = GlobalID::Locator.locate_signed(signed_cart, for: AGENT_PAYMENT_CART_PURPOSE)
        return report_unreadable_cart(payment_intent) if cart.nil?
        return unless charge_stands?(payment_intent.id)

        cart.with_lock do
          sessions = payment_session_class.where(payment_method: self, external_id: payment_intent.id)
          sessions.first || create_recovered_session(cart, payment_intent)
        end
      rescue ActiveRecord::RecordNotFound => e
        # Nothing here can hold the money or give it back, so staff have to.
        Rails.error.report(e, handled: false, severity: :error, source: 'spree_stripe',
                              context: { payment_intent_id: payment_intent.id, payment_method_id: id })
        nil
      rescue ActiveRecord::AdapterError, Stripe::StripeError
        # Any other answer than "send it again" would drop the charge, and a
        # database can end the wait for the lock with several errors.
        raise Spree::PaymentMethod::WebhookSessionPendingError
      end

      # An event can be days late, and staff can have released or refunded a
      # charge that Spree had no record of by then.
      def charge_stands?(payment_intent_id)
        payment_intent = retrieve_payment_intent(payment_intent_id)
        return false unless payment_intent_in_progress?(payment_intent)

        return true if payment_intent.latest_charge.blank?

        charge = retrieve_charge(payment_intent.latest_charge)
        return true unless charge.amount_refunded.to_i.positive?

        report_partly_refunded_charge(payment_intent) unless charge.refunded
        false
      end

      # Staff began returning it at Stripe. What is left no longer pays for the
      # cart, so they decide about the rest.
      def report_partly_refunded_charge(payment_intent)
        error = Spree::Core::GatewayError.new("Payment intent #{payment_intent.id} was partly refunded at Stripe before Spree recorded it")
        Rails.error.report(error, handled: true, severity: :warning, source: 'spree_stripe',
                                  context: { payment_intent_id: payment_intent.id, payment_method_id: id })
      end

      def cart_token_digest(owner)
        Digest::SHA256.hexdigest(owner.token.to_s)
      end

      # Usually another installation's payment. It is also what a charge made
      # before this one's secret_key_base changed looks like, so staff are told.
      def report_unreadable_cart(payment_intent)
        error = ActiveSupport::MessageVerifier::InvalidSignature.new("Payment intent #{payment_intent.id} names a cart signed with another key")
        Rails.error.report(error, handled: true, severity: :warning, source: 'spree_stripe',
                                  context: { payment_intent_id: payment_intent.id, payment_method_id: id })
        nil
      end

      # A cart placed meanwhile with another payment has its sessions on the
      # order, where settling this one returns what is no longer owed.
      def create_recovered_session(cart, payment_intent)
        owner = cart.order_group&.orders&.first || cart.order || cart
        currency = payment_intent.currency.upcase

        payment_session_class.create!(
          owner: owner, payment_method: self, status: 'pending', external_id: payment_intent.id,
          amount: SpreeStripe::Units.from_stripe(payment_intent.amount, currency), currency: currency,
          customer: owner.customer, external_data: {}
        ).tap(&:process)
      end

      def agent_payment_method_data(instrument, idempotency_key)
        credential = instrument[:credential]
        token = credential[:token] if credential.is_a?(Hash)
        raise Spree::AgentPayments::InstrumentNotAccepted, unusable_credential_message unless token.is_a?(String) && token.present?

        case [instrument[:type], credential[:type]]
        when %w[card stripe_payment_token]
          { shared_payment_granted_token: token }
        when %w[apple_pay pk_payment_token]
          raise Spree::AgentPayments::InstrumentNotAccepted, unusable_credential_message if apple_pay_merchant_identifiers.empty?

          { type: 'card', card: { token: exchange_apple_pay_token(token, idempotency_key) } }
        else
          raise Spree::AgentPayments::InstrumentNotAccepted, unusable_credential_message
        end
      end

      # Trades Apple's encrypted payment for a Stripe card token. Stripe
      # documents no call for a seller's server; these are the parameters its
      # own iOS library sends.
      #
      # @param serialized_token [String] a PKPaymentToken as JSON
      # @return [String] the Stripe token's id
      def exchange_apple_pay_token(serialized_token, idempotency_key)
        apple_token = JSON.parse(serialized_token)
        payment_data = apple_token['paymentData'] if apple_token.is_a?(Hash)
        raise Spree::AgentPayments::InstrumentNotAccepted, unusable_credential_message if payment_data.blank?

        card = apple_token['paymentMethod'].is_a?(Hash) ? apple_token['paymentMethod'] : {}
        payload = {
          pk_token: payment_data.is_a?(String) ? payment_data : payment_data.to_json,
          pk_token_instrument_name: card['displayName'],
          pk_token_payment_network: card['network'],
          pk_token_transaction_id: apple_token['transactionIdentifier']
        }.compact

        send_request { |opts| Stripe::Token.create(payload, opts.merge(idempotency_key: "#{idempotency_key}-token")) }.id
      rescue JSON::ParserError
        raise Spree::AgentPayments::InstrumentNotAccepted, unusable_credential_message
      end

      def unusable_credential_message
        I18n.t('spree.stripe.agent_payments.unusable_credential')
      end

      # The same until the cart has recorded a new session, so a decline can be
      # tried again with the same card.
      def agent_charge_idempotency_key(order, instrument)
        credential = instrument[:credential]
        parts = [prefixed_id, order.prefixed_id, order.payment_sessions.count]
        parts += credential.values_at(:type, :token) if credential.is_a?(Hash)
        "spree-agent-#{Digest::SHA256.hexdigest(parts.join('|'))}"
      end

      # Whether an agent's payment is still open: with the buyer, or at Stripe.
      def agent_payment_open?(payment_intent)
        payment_intent.status.in?(%w[requires_action processing]) && agent_payment?(payment_intent)
      end

      # A charge whose answer was lost holds the cart. When it turns out to need
      # the buyer, nothing was taken, and failing the session is what lets them
      # pay for the cart another way.
      def held_for_buyer_action?(payment_session, payment_intent)
        payment_session.processing? && payment_intent.status == 'requires_action'
      end

      def agent_payment?(payment_intent)
        metadata = payment_intent.try(:metadata)
        metadata.present? && metadata[AGENT_PAYMENT_METADATA_KEY] == prefixed_id
      end

      # @return [ActiveSupport::HashWithIndifferentAccess, nil]
      def agent_instrument_from(external_data)
        data = external_data.respond_to?(:to_unsafe_h) ? external_data.to_unsafe_h : external_data.to_h
        data.with_indifferent_access[:agent_instrument]
      end

      def agent_instruments(profile_id)
        identifiers = apple_pay_merchant_identifiers
        [
          { type: 'card' },
          { type: 'link', config: { business_profile: profile_id } },
          ({ type: 'apple_pay', config: { apple_pay_merchant_identifiers: identifiers } } if identifiers.any?)
        ].compact
      end

      def apple_pay_merchant_identifiers
        Array(preferred_apple_pay_merchant_identifiers).map { |identifier| identifier.to_s.strip }.reject(&:empty?)
      end

      def profile_requirement
        profile_id = read_agent_profile_id
        agent_requirement('stripe_profile', profile_id ? 'met' : 'unmet', profile_id ? 'profile_met' : 'profile_missing', PROFILES_URL)
      rescue Stripe::StripeError => e
        agent_requirement('stripe_profile', 'unmet', 'profile_unreadable', PROFILES_URL, reason: e.message)
      end

      def country_requirement
        country = send_request { |opts| Stripe::Account.retrieve(nil, opts) }.country
        supported = AGENT_PAYMENT_COUNTRIES.include?(country)
        agent_requirement('stripe_country', supported ? 'met' : 'unmet', supported ? 'country_met' : 'country_unsupported', COUNTRIES_URL,
                          country: country)
      rescue Stripe::StripeError
        agent_requirement('stripe_country', 'unknown', 'country_unknown', COUNTRIES_URL)
      end

      def agents_requirement
        agent_requirement('stripe_agents', 'unknown', 'agents', AGENTS_URL)
      end

      def apple_pay_requirement
        status = apple_pay_merchant_identifiers.any? ? 'met' : 'optional'
        agent_requirement('stripe_apple_pay', status, status == 'met' ? 'apple_pay_met' : 'apple_pay_missing', APPLE_PAY_URL)
      end

      def agent_requirement(code, status, message, url, **values)
        Spree::AgentPayments::Requirement.new(
          code: code, status: status, url: url, message: I18n.t("spree.stripe.agent_payments.requirements.#{message}", **values)
        )
      end

      # The account's own profile for the mode of its key, or nil when it has
      # none. Kept with the key it was read by for the save that follows.
      #
      # @return [String, nil]
      # @raise [Stripe::StripeError] when Stripe cannot answer
      def read_agent_profile_id
        profile = preview_request(:get, '/v2/network/business_profiles/me', stripe_version: PROFILE_API_VERSION)
        remember_agent_profile(profile[:id].presence)
      rescue Stripe::InvalidRequestError => e
        raise unless e.http_status == 404

        remember_agent_profile(nil)
      end

      def remember_agent_profile(profile_id)
        @agent_profile_read = { secret_key: preferred_secret_key, id: profile_id }
        profile_id
      end

      # A profile belongs to one account and mode, so another key needs its
      # own, and one never read is asked for on every save.
      def agent_profile_outdated?
        agent_payments_enabled? &&
          (preferred_agent_profile_id.blank? || enabling_agent_payments? || preferred_secret_key_changed?)
      end

      # Without a profile no handler is offered, so a failed read is reported
      # and never blocks the save.
      def refresh_agent_profile
        just_read = @agent_profile_read if @agent_profile_read&.fetch(:secret_key) == preferred_secret_key
        self.preferred_agent_profile_id = just_read ? just_read[:id] : read_agent_profile_id
      rescue Stripe::StripeError => e
        Rails.error.report(e, handled: true, context: { payment_method_id: id }, source: 'spree_stripe')
        self.preferred_agent_profile_id = nil
      ensure
        @agent_profile_read = nil
      end

      def authorize_test_payment
        usage_limits = { currency: TEST_PAYMENT[:currency], max_amount: TEST_PAYMENT[:amount], expires_at: 1.hour.from_now.to_i }
        token = preview_request(:post, '/v1/test_helpers/shared_payment/granted_tokens',
                                stripe_version: SHARED_PAYMENT_API_VERSION,
                                params: { payment_method: 'pm_card_visa', usage_limits: usage_limits })

        send_request do |opts|
          Stripe::PaymentIntent.create(
            {
              **TEST_PAYMENT,
              confirm: true,
              capture_method: PaymentSessions::MANUAL_CAPTURE_METHOD,
              automatic_payment_methods: { enabled: true, allow_redirects: 'never' },
              payment_method_data: { shared_payment_granted_token: token[:id] }
            },
            opts.merge(stripe_version: SHARED_PAYMENT_API_VERSION)
          )
        end
      end

      # The Stripe gem has no classes for these endpoints yet.
      def preview_request(method, path, stripe_version:, params: {})
        send_request do |opts|
          client = Stripe::StripeClient.new(opts[:api_key])
          client.deserialize(client.raw_request(method, path, params: params, opts: { stripe_version: stripe_version }).http_body)
        end
      end
    end
  end
end
