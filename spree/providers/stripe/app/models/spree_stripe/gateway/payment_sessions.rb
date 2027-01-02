module SpreeStripe
  class Gateway < ::Spree::Gateway
    # A Stripe payment session is a Stripe payment intent: creating the session
    # creates the intent, and the session stores its id as the external id.
    # Intents are Stripe-side API objects — there is no intent record in Spree.
    module PaymentSessions
      extend ActiveSupport::Concern

      # Banks confirm these asynchronously, so `processing` is as good as accepted.
      DELAYED_NOTIFICATION_PAYMENT_METHOD_TYPES = %w[sepa_debit us_bank_account].freeze
      # Funds arrive out of band, leaving the intent in `requires_action`.
      BANK_PAYMENT_METHOD_TYPES = %w[customer_balance us_bank_account].freeze
      # next_action.type Stripe sets while an ACH debit awaits verification.
      MICRODEPOSIT_VERIFICATION_ACTION = 'verify_with_microdeposits'.freeze
      MANUAL_CAPTURE_METHOD = 'manual'.freeze
      SETUP_FUTURE_USAGE = 'off_session'.freeze

      # Not a decision about the intent. A timeout and an outage may not have
      # arrived; a rate limit was turned away before Stripe looked; a bad key
      # or a missing permission never reached the intent. A refusal of the
      # cancel itself is an InvalidRequestError and stays out of this list.
      RETRYABLE_STRIPE_ERRORS = [
        Stripe::APIConnectionError,
        Stripe::RateLimitError,
        Stripe::APIError,
        Stripe::AuthenticationError,
        Stripe::PermissionError
      ].freeze

      # Stripe refused the payment method the client named: unknown to the
      # account, attached to another customer, or already used up. The
      # request's fault, answered as a validation error and never reported.
      class PaymentMethodRejected < Spree::Core::GatewayError; end

      # Stripe refused a change because of the intent's state (canceled,
      # already succeeded, processing). Only this refusal is worth asking
      # Stripe about again; a timeout or outage is raised as it came.
      class IntentStateRefused < Spree::Core::GatewayError; end

      INTENT_STATE_ERROR_CODE = 'payment_intent_unexpected_state'.freeze

      def session_required?
        true
      end

      def payment_session_class
        Spree::PaymentSessions::Stripe
      end

      # Opens a new session on every call. Each earlier session that can still
      # be paid is canceled once the new intent exists: every open intent can
      # be paid on its own, so a reloaded checkout would charge the buyer
      # twice. A session Stripe has already accepted, a card charge still in
      # flight, or one this cart has already completed is left as it is and
      # the request fails before anything is created, because that money is
      # not dropped to make room for another session.
      #
      # Nothing is canceled until Stripe has accepted the new intent, so a
      # request it refuses — a payment method that is not the customer's, an
      # outage — leaves the buyer's open session payable. A payment method
      # Stripe refuses is answered with an unsaved session carrying the error.
      #
      # Every new card is saved for off-session charges. A session asked to
      # save the source for unattended payments also saves a payment method
      # the buyer brings, and offers only methods that can be reused, so it
      # needs a Stripe customer to keep the source on.
      #
      # @param order [Spree::Cart, Spree::Order]
      # @param save_for_unattended_payments [Boolean] the source will be charged
      #   again with no buyer present
      # @return [Spree::PaymentSessions::Stripe] unsaved, with errors, when
      #   Stripe refuses the payment method
      # @raise [Spree::Core::GatewayError] when a session has already been
      #   paid, or an earlier one could not be canceled
      def create_payment_session(order:, amount: nil, external_data: {}, save_for_unattended_payments: false)
        total = amount.presence || order.total_minus_store_credits
        stripe_amount = SpreeStripe::Units.to_stripe(total, order.currency)

        raise Spree::Core::GatewayError, I18n.t('spree.stripe.payment_session_errors.zero_amount') if stripe_amount.zero?

        agent_instrument = agent_instrument_from(external_data)
        return create_agent_payment_session(order, total, stripe_amount, agent_instrument) if agent_instrument

        stripe_payment_method_id = external_data[:stripe_payment_method_id] || external_data['stripe_payment_method_id']
        if save_for_unattended_payments && order.customer.blank?
          raise Spree::Core::GatewayError, I18n.t('spree.stripe.payment_session_errors.customer_required_for_unattended_payments')
        end

        open_sessions = replaceable_sessions(order)

        gateway_customer = fetch_or_create_customer(order: order)

        begin
          response = create_payment_intent(
            stripe_amount, order,
            payment_method_id: stripe_payment_method_id,
            customer_profile_id: gateway_customer&.profile_id,
            save_for_unattended_payments: save_for_unattended_payments
          )
        rescue PaymentMethodRejected
          return rejected_payment_session(order, total)
        end

        ephemeral_key_response = create_ephemeral_key(gateway_customer.profile_id) if gateway_customer.present?

        replace_open_sessions(open_sessions, replacement_intent_id: response.authorization)

        payment_session_class.create!(
          owner: order,
          payment_method: self,
          amount: total,
          currency: order.currency,
          status: 'pending',
          external_id: response.authorization,
          customer: order.customer,
          customer_external_id: gateway_customer&.profile_id,
          external_data: {
            'client_secret' => response.params['client_secret'],
            'ephemeral_key_secret' => ephemeral_key_response&.params&.dig('secret'),
            'stripe_payment_method_id' => stripe_payment_method_id
          }.compact
        )
      end

      def update_payment_session(payment_session:, amount: nil, external_data: {})
        if agent_instrument_from(external_data)
          raise Spree::AgentPayments::InstrumentNotAccepted, I18n.t('spree.stripe.agent_payments.new_session_required')
        end

        attrs = {}
        stripe_amount = nil

        if amount.present?
          attrs[:amount] = amount
          stripe_amount = SpreeStripe::Units.to_stripe(amount, payment_session.currency)
        end

        stripe_payment_method_id = external_data[:stripe_payment_method_id] || external_data['stripe_payment_method_id']

        begin
          update_payment_intent(
            payment_session.external_id,
            stripe_amount || SpreeStripe::Units.to_stripe(payment_session.amount, payment_session.currency),
            payment_session.currency,
            payment_session.owner,
            stripe_payment_method_id
          )
        rescue PaymentMethodRejected
          payment_session.errors.add(:base, :payment_method_rejected, message: I18n.t('spree.stripe.payment_session_errors.payment_method_rejected'))
          return payment_session
        rescue IntentStateRefused
          # Stripe refuses every change to an intent canceled outside this
          # request — from the Stripe dashboard, or by a cancel whose session
          # update never landed. Nobody can pay it, so the session is closed
          # to match and the client is told to open a new one, instead of the
          # refusal surfacing as an outage. Only Stripe reporting the intent
          # canceled closes it: an intent the keys cannot find may belong to
          # another account or mode the method was switched from, and still be
          # payable there. Any other refusal is raised. A timeout or outage
          # is not this refusal and is raised without asking Stripe again,
          # so the cart's lock is not held for a second call.
          raise unless payment_intent_canceled_after_refusal?(payment_session.external_id)

          payment_session.cancel
          payment_session.errors.add(:base, :closed, message: I18n.t('spree.stripe.payment_session_errors.closed'))
          return payment_session
        end

        attrs[:external_data] = (payment_session.external_data || {}).merge(external_data.stringify_keys) if external_data.present?

        payment_session.update!(attrs) if attrs.any?
      end

      # Verifies the intent with Stripe, creates the Payment record and patches
      # wallet address data.
      #
      # Does NOT complete the order — Carts::Complete owns that.
      def complete_payment_session(payment_session:, params: {})
        stripe_payment_intent = retrieve_payment_intent(payment_session.external_id)

        unless payment_intent_accepted?(stripe_payment_intent)
          if agent_payment_open?(stripe_payment_intent)
            payment_session.process if stripe_payment_intent.status == 'processing'
          elsif payment_session.can_fail?
            fail_session(payment_session, stripe_payment_intent)
          end
          return payment_session
        end

        payment_session.process if payment_session.can_process?

        charge = payment_session.stripe_charge
        patch_wallet_address(payment_session.owner, charge) if charge.present?

        # `succeeded` is the only status where funds have moved. The other
        # accepted statuses — requires_capture (manual capture), processing
        # (delayed-notification banks), requires_action (bank transfer awaiting
        # funds) — settle as authorization-only, completed later by webhook or
        # explicit capture.
        payment_session.settle_payment!(
          captured: payment_intent_successful?(stripe_payment_intent),
          metadata: provider_metadata(stripe_payment_intent)
        )

        payment_session.complete unless payment_session.completed?
        payment_session
      end

      # Stripe refuses once money has moved, and that refusal is raised so the
      # session is never shown as canceled while its money stands. An intent
      # already canceled at Stripe, or unknown to the account the keys now
      # reach, can no longer be paid, so its session is canceled all the same.
      # A timeout, a rate limit, an outage, or rejected credentials is raised
      # as Stripe's own error: wrapped as a refusal, the unused-session job
      # would count the intent handled while the buyer can still pay it.
      #
      # @param payment_session [Spree::PaymentSessions::Stripe]
      # @return [Boolean] whether the session was canceled
      # @raise [Spree::Core::PaymentInProgressError] when Stripe refuses because
      #   it has accepted the payment
      # @raise [Spree::Core::GatewayError] when Stripe refuses for another reason
      # @raise [Stripe::StripeError] when Stripe could not be asked
      def cancel_payment_session(payment_session:)
        cancel_payment_intent(payment_session.external_id)
        payment_session.cancel
      rescue *RETRYABLE_STRIPE_ERRORS
        raise
      rescue Stripe::StripeError => error
        payment_intent = find_payment_intent(payment_session.external_id)
        if payment_intent && payment_intent.status != 'canceled'
          raise (payment_intent_in_progress?(payment_intent) ? Spree::Core::PaymentInProgressError : Spree::Core::GatewayError),
                error.message
        end

        payment_session.cancel
      end

      def retrieve_payment_intent(payment_intent_id)
        send_request { |opts| Stripe::PaymentIntent.retrieve({ id: payment_intent_id, expand: ['payment_method'] }, opts) }
      end

      def confirm_payment_intent(payment_intent_id, payment_method_id: nil, off_session: false)
        # Expanded like a retrieve, so the answer can be read for its payment method type.
        payload = { payment_method: payment_method_id, off_session: (true if off_session), expand: ['payment_method'] }.compact

        send_request { |opts| Stripe::PaymentIntent.confirm(payment_intent_id, payload, opts) }
      end

      def capture_payment_intent(payment_intent_id, stripe_amount)
        send_request { |opts| Stripe::PaymentIntent.capture(payment_intent_id, { amount_to_capture: stripe_amount }, opts) }
      end

      def cancel_payment_intent(payment_intent_id)
        send_request { |opts| Stripe::PaymentIntent.cancel(payment_intent_id, {}, opts) }
      end

      # Whether the intent has progressed far enough to record a payment. The
      # acceptable statuses depend on how the money moves: manual capture stops
      # at `requires_capture`, delayed-notification banks sit in `processing`,
      # and bank transfers wait for funds in `requires_action`.
      def payment_intent_accepted?(payment_intent)
        statuses = %w[succeeded]
        statuses << 'requires_capture' if payment_intent_manual_capture?(payment_intent)
        statuses << 'processing' if payment_intent_type_in?(payment_intent, DELAYED_NOTIFICATION_PAYMENT_METHOD_TYPES)
        statuses << 'requires_action' if payment_intent_charge_not_required?(payment_intent) &&
                                         !payment_intent_awaiting_microdeposits?(payment_intent)

        payment_intent.status.in?(statuses)
      end

      # What the intent took and the charge it took it with, which core checks
      # against the session (Spree::PaymentSession::PROVIDER_KEYS).
      #
      # @param payment_intent [Stripe::PaymentIntent, Hash] the intent, or a webhook event's copy of it
      # @return [Hash{String => String}]
      def provider_metadata(payment_intent)
        currency = payment_intent[:currency].to_s.upcase
        charge = payment_intent[:latest_charge]
        {
          'amount' => (SpreeStripe::Units.from_stripe(payment_intent[:amount], currency).to_s('F') if payment_intent[:amount] && currency.present?),
          'currency' => currency.presence,
          'reference' => charge.is_a?(String) ? charge : charge&.[](:id)
        }.compact
      end

      def payment_intent_successful?(payment_intent)
        payment_intent.status == 'succeeded'
      end

      def payment_intent_requires_capture?(payment_intent)
        payment_intent.status == 'requires_capture'
      end

      # Bank transfers settle without a charge object, so the payment source has
      # to be built from the intent instead.
      def payment_intent_charge_not_required?(payment_intent)
        payment_intent_type_in?(payment_intent, BANK_PAYMENT_METHOD_TYPES)
      end

      # ACH debits sit in requires_action until the customer confirms the two
      # microdeposit amounts. Funds are not on their way yet, so the session
      # must not settle — Stripe reports the eventual outcome by webhook.
      def payment_intent_awaiting_microdeposits?(payment_intent)
        next_action = payment_intent.try(:next_action)
        return false unless next_action.respond_to?(:type)

        next_action.type.to_s == MICRODEPOSIT_VERIFICATION_ACTION
      end

      def payment_intent_manual_capture?(payment_intent)
        payment_intent.respond_to?(:capture_method) && payment_intent.capture_method == MANUAL_CAPTURE_METHOD
      end

      private

      def fail_session(payment_session, payment_intent)
        payment_session.fail(failure_kind: intent_failure_kind(payment_intent),
                             reason: intent_failure_reason(payment_intent),
                             reason_code: intent_failure_code(payment_intent),
                             reference: intent_failure_reference(payment_intent))
      end

      # The sessions a new one replaces, read before anything is created or
      # canceled. Every still-payable intent is read first: a later one that
      # Stripe has already accepted must not be reached after an earlier one
      # was dropped. A completed session is the same refusal with no provider
      # call: the cart already has its payment.
      #
      # @return [Array<Spree::PaymentSessions::Stripe>]
      # @raise [Spree::Core::PaymentInProgressError] when a payment is already under way
      def replaceable_sessions(order)
        sessions = order.payment_sessions.where(payment_method: self)
        if sessions.exists?(status: 'completed')
          raise Spree::Core::PaymentInProgressError, I18n.t('spree.stripe.payment_session_errors.payment_in_progress')
        end

        # A failed confirm leaves the intent payable. It is canceled with the
        # open ones, unless its charge is still in flight.
        open_sessions = sessions.active.order(:id).to_a + sessions.where(status: 'failed').order(:id).to_a

        refuse_if_payment_in_progress(open_sessions)

        open_sessions
      rescue *RETRYABLE_STRIPE_ERRORS => error
        # Checkout speaks GatewayError. The unused-session job does not: it
        # retries these, and has to see them unwrapped. An earlier session
        # Stripe could not be asked about may have taken the money.
        raise Spree::Core::PaymentInProgressError, error.message
      end

      # Cancels the sessions the new intent replaces. Each one is read again
      # first: creating the new intent takes time, and an earlier intent the
      # buyer paid meanwhile may now be authorized (`requires_capture`), which
      # Stripe would let us cancel, releasing the authorization. If any is
      # accepted or in flight, nothing is canceled. One that Stripe accepts
      # between that read and its cancel request cannot be canceled once it
      # has succeeded. Either way the request fails, and the new intent is
      # canceled too, so the buyer is never left with two.
      #
      # @param replacement_intent_id [String, nil] nil when the new intent is
      #   created only afterwards
      def replace_open_sessions(open_sessions, replacement_intent_id: nil)
        refuse_if_payment_in_progress(open_sessions)

        open_sessions.each do |payment_session|
          cancel_payment_session(payment_session: payment_session)
        end
      rescue Spree::Core::GatewayError, *RETRYABLE_STRIPE_ERRORS => error
        discard_payment_intent(replacement_intent_id) if replacement_intent_id
        raise if error.is_a?(Spree::Core::GatewayError)

        raise Spree::Core::PaymentInProgressError, error.message
      end

      # @raise [Spree::Core::PaymentInProgressError] when Stripe has accepted any of the
      #   sessions' intents, or a charge for one is still in flight
      def refuse_if_payment_in_progress(payment_sessions)
        payment_sessions.each do |payment_session|
          payment_intent = find_payment_intent(payment_session.external_id)
          next unless payment_intent && payment_intent_in_progress?(payment_intent)

          raise Spree::Core::PaymentInProgressError, I18n.t('spree.stripe.payment_session_errors.payment_in_progress')
        end
      end

      # Its client secret was never handed out, so nobody can pay it. A
      # failure here is reported rather than raised: the request is already
      # failing for the reason that brought it here.
      def discard_payment_intent(payment_intent_id)
        cancel_payment_intent(payment_intent_id)
      rescue Stripe::StripeError => error
        Rails.error.report(error, context: { payment_intent_id: payment_intent_id }, source: 'spree_stripe')
      end

      # @return [Spree::PaymentSessions::Stripe] unsaved, carrying the refusal
      def rejected_payment_session(order, total, message: I18n.t('spree.stripe.payment_session_errors.payment_method_rejected'))
        payment_session_class.new(
          owner: order,
          payment_method: self,
          amount: total,
          currency: order.currency,
          customer: order.customer
        ).tap do |payment_session|
          payment_session.errors.add(:base, :payment_method_rejected, message: message)
        end
      end

      # A payment method Stripe will not take for this intent is the client's
      # mistake: it is raised as PaymentMethodRejected for the caller to turn
      # into a validation error. Any other refusal stays a GatewayError.
      def protect_payment_method_from_error
        yield
      rescue Stripe::InvalidRequestError => error
        raise PaymentMethodRejected, error.message if error.param.to_s == 'payment_method'
        raise IntentStateRefused, error.message if error.code.to_s == INTENT_STATE_ERROR_CODE

        raise
      end

      # A card can sit in `processing` while its charge is in flight.
      # `payment_intent_accepted?` does not record that yet, and canceling
      # the intent can drop or refund the charge.
      # An intent in +requires_capture+ holds an authorization whatever its
      # capture method says, and canceling it releases the buyer's money.
      def payment_intent_in_progress?(payment_intent)
        payment_intent.status.in?(%w[processing requires_capture]) || payment_intent_accepted?(payment_intent)
      end

      # nil when the account the keys now reach has no such intent.
      def find_payment_intent(payment_intent_id)
        retrieve_payment_intent(payment_intent_id)
      rescue Stripe::InvalidRequestError => error
        raise Spree::Core::GatewayError, error.message unless error.code == 'resource_missing'
      rescue *RETRYABLE_STRIPE_ERRORS
        raise
      rescue Stripe::StripeError => error
        raise Spree::Core::GatewayError, error.message
      end

      # Asked only to explain a refusal already in hand: when Stripe cannot be
      # asked, the original refusal is the one raised.
      def payment_intent_canceled_after_refusal?(payment_intent_id)
        find_payment_intent(payment_intent_id)&.status == 'canceled'
      rescue Stripe::StripeError, Spree::Core::GatewayError
        false
      end

      # An admin payment is saved with a card and no intent. Storefront
      # payments already have one from the session. The intent is not confirmed
      # here: the id is stored first, and the charge is a later confirm.
      #
      # @param manual_capture [Boolean, nil] true holds the money whatever the
      #   method's capture setting, as an authorization asks; nil follows it
      def ensure_payment_intent_exists_for_payment(payment, money, payment_source = nil, manual_capture: nil)
        return payment if payment.response_code.present?

        payment_source ||= payment.source
        return payment if payment_source&.gateway_payment_profile_id.blank?

        response = create_payment_intent(
          SpreeStripe::Units.to_stripe(money || payment.amount, payment.currency),
          payment.owner,
          payment_method_id: payment_source.gateway_payment_profile_id,
          customer_profile_id: payment_source.gateway_customer_profile_id,
          **{ manual_capture: manual_capture }.compact
        )

        payment.update_columns(response_code: response.authorization, updated_at: Time.current)
        payment
      end

      # @param order [Spree::Cart, Spree::Order]
      # @return [Spree::PaymentResponse]
      def create_payment_intent(stripe_amount, order, payment_method_id: nil, customer_profile_id: nil, manual_capture: nil,
                                save_for_unattended_payments: false)
        payload = {
          **payment_intent_payload(stripe_amount, order, manual_capture: manual_capture),
          customer: customer_profile_id,
          payment_method: payment_method_id,
          automatic_payment_methods: { enabled: true },
          setup_future_usage: (SETUP_FUTURE_USAGE if save_for_unattended_payments)
        }.compact

        # A saved payment method is already tokenized; a new one is stored so it
        # can be charged off-session later.
        payload[:payment_method_options] = {
          card: { setup_future_usage: SETUP_FUTURE_USAGE },
          sepa_debit: { setup_future_usage: SETUP_FUTURE_USAGE }
        } if payment_method_id.blank?

        protect_from_error do
          response = protect_payment_method_from_error do
            send_request { |opts| Stripe::PaymentIntent.create(payload, opts) }
          end

          success(response.id, response)
        end
      end

      # What every new intent for an order carries, however it is paid.
      def payment_intent_payload(stripe_amount, order, manual_capture: nil)
        {
          amount: stripe_amount,
          currency: order.currency,
          # Stripe knows only "charge now" or "authorize now, capture later",
          # so both on_dispatch and manual map to its manual capture.
          capture_method: (MANUAL_CAPTURE_METHOD if manual_capture || !capture_at_checkout?),
          statement_descriptor_suffix: statement_descriptor_suffix_for(order),
          transfer_group: order.number,
          metadata: { spree_order_id: order.id },
          shipping: shipping_payload(order.ship_address)
        }.compact
      end

      # Only the fields that can legitimately change while a session is pending.
      def update_payment_intent(payment_intent_id, stripe_amount, currency, order, payment_method_id = nil)
        protect_from_error do
          payload = {
            amount: stripe_amount,
            currency: currency,
            customer: fetch_or_create_customer(order: order)&.profile_id,
            payment_method: payment_method_id,
            shipping: shipping_payload(order.ship_address)
          }.compact

          response = protect_payment_method_from_error do
            send_request { |opts| Stripe::PaymentIntent.update(payment_intent_id, payload, opts) }
          end

          success(response.id, response)
        end
      end

      # Stripe requires address1 on a shipping address; Spree does not always
      # demand one, so an incomplete address is omitted rather than rejected.
      #
      # @return [Hash, nil]
      def shipping_payload(ship_address)
        return if ship_address.blank?

        # Validated on a duplicate: `invalid?` populates errors on the record,
        # and clearing them afterwards would still stomp whatever the caller
        # had collected on the live address.
        return if ship_address.address1.blank? || ship_address.dup.invalid?

        {
          address: {
            city: ship_address.city,
            country: ship_address.country_code,
            line1: ship_address.address1,
            line2: ship_address.address2,
            postal_code: ship_address.postal_code,
            state: ship_address.state_code
          },
          name: ship_address.full_name
        }
      end

      def statement_descriptor_suffix_for(order)
        SpreeStripe::StatementDescriptorSuffixPresenter.new(order_description: order.number).call
      end

      # An intent nobody has tried to pay yet may carry no payment method.
      def payment_intent_type_in?(payment_intent, types)
        payment_method = payment_intent.try(:payment_method)
        return false unless payment_method.respond_to?(:type)

        payment_method.type.in?(types)
      end

      # Quick checkout (Apple Pay / Google Pay) confirms payment before the
      # storefront has a billing address, so it arrives on the Stripe charge.
      #
      # @param owner [Spree::Cart, Spree::Order]
      def patch_wallet_address(owner, charge)
        return if charge.blank?

        billing_details = charge.billing_details
        address = billing_details.address

        owner.email ||= billing_details.email
        owner.save! if owner.email_changed?

        return if owner.bill_address.present? && owner.bill_address.valid?

        country = (address.country.presence && Spree::Country.by_iso(address.country)) ||
                  owner.store.default_market&.default_country ||
                  Spree::Country.by_iso('US')

        # Countries are reference data now, not records — addresses name one by
        # ISO code rather than holding a foreign key.
        owner.bill_address ||= Spree::Address.new(country_code: country.iso, owner: owner.customer)
        owner.bill_address.quick_checkout = true

        # Google Pay sometimes omits the name entirely.
        first_name = billing_details.name&.split(' ')&.first || owner.ship_address&.first_name || owner.customer&.first_name
        last_name = billing_details.name&.split(' ')&.last || owner.ship_address&.last_name || owner.customer&.last_name

        owner.bill_address.first_name ||= first_name
        owner.bill_address.last_name ||= last_name
        owner.bill_address.phone ||= billing_details.phone
        owner.bill_address.address1 ||= address.line1
        owner.bill_address.address2 ||= address.line2
        owner.bill_address.city ||= address.city
        owner.bill_address.postal_code ||= address.postal_code

        # Stripe sends whatever the wallet had — a code or a full name — so it
        # is resolved to a current subdivision code. The free-text state_name
        # is kept as the fallback for countries without subdivisions, and as a
        # record of what the wallet actually said.
        state_name = address.state
        if country.states_required?
          owner.bill_address.state_code ||= Spree::IsoData.subdivision_code(country.iso, state_name)
        end
        owner.bill_address.state_name ||= state_name

        if owner.bill_address.invalid?
          return if owner.ship_address.blank?

          owner.bill_address = owner.ship_address
        end

        owner.bill_address.save! if owner.bill_address&.changed?
        owner.save!

        copy_bill_info_to_customer(owner) if owner.customer.present?
      end

      def copy_bill_info_to_customer(owner)
        customer = owner.customer
        customer.first_name ||= owner.bill_address.first_name
        customer.last_name ||= owner.bill_address.last_name
        customer.phone ||= owner.bill_address.phone
        customer.bill_address_id ||= owner.bill_address.id
        customer.save! if customer.changed?
      end
    end
  end
end
