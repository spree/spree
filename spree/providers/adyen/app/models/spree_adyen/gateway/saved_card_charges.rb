module SpreeAdyen
  class Gateway < ::Spree::Gateway
    # A saved card charged with no shopper present and no checkout session, as
    # staff do from the admin: Checkout /payments with the card Adyen stores.
    # Adyen's answer settles the payment; its AUTHORISATION webhook carries no
    # session id, so it is never acted on and nothing is counted twice.
    module SavedCardCharges
      extend ActiveSupport::Concern

      CHARGE_ACTION = 'authorise'.freeze
      # On the payment: the attempt last sent to Adyen, its capture setting and
      # the amount it asked for.
      CHARGE_SENT = 'adyen_charge_sent'.freeze
      REFUSED_CODES = %w[Refused Error Cancelled].freeze
      # Answers asking the shopper to act, which nobody is there to do.
      SHOPPER_ACTION_CODES = %w[RedirectShopper IdentifyShopper ChallengeShopper PresentToShopper].freeze
      # Adyen's refusal reason codes as the failure kinds they name
      # (Spree::PaymentResponse::FAILURE_KINDS); any other code is recorded as
      # declined.
      REFUSAL_FAILURE_KINDS = {
        '3' => :call_issuer, # Referral
        '4' => :provider_error, # Acquirer Error
        '5' => :source_invalid, # Blocked Card
        '6' => :expired_card,
        '7' => :processing_error, # Invalid Amount
        '8' => :incorrect_number,
        '9' => :issuer_unavailable,
        '10' => :source_unsupported, # Not supported
        '11' => :authentication_failed, # 3D Not Authenticated
        '12' => :insufficient_funds, # Not enough balance
        '14' => :fraud_suspected, # Acquirer Fraud
        '17' => :incorrect_pin,
        '18' => :incorrect_pin, # Pin tries exceeded
        '20' => :risk_rule, # FRAUD: the merchant's risk rules scored it
        '21' => :processing_error, # Not Submitted
        '22' => :risk_rule, # FRAUD-CANCELLED
        '23' => :source_unsupported, # Transaction Not Permitted
        '24' => :incorrect_cvc, # CVC Declined
        '25' => :source_invalid, # Restricted Card
        '26' => :authorization_revoked, # Revocation Of Auth
        '28' => :transaction_limit_exceeded, # Withdrawal amount exceeded
        '29' => :transaction_limit_exceeded, # Withdrawal count exceeded
        '31' => :fraud_suspected, # Issuer Suspected Fraud
        '32' => :incorrect_address, # AVS Declined
        '38' => :authentication_required,
        '42' => :authentication_failed, # 3DS Authentication Error
        '46' => :source_invalid, # blocked by Adyen to prevent excessive retry fees
        '50' => :authorization_revoked # Token Revoked
      }.freeze

      def unattended_payments_supported?
        true
      end

      private

      def charged_without_session?(payment)
        payment.response_code.present? && payment.response_code == PspReference.of(payment)
      end

      # Adyen already holds the authorisation, so the card is not charged
      # again. A purchase of money Adyen only holds is a capture request,
      # answered and raised as #capture does: the payment waits for Adyen's
      # webhook, and one whose request got no answer is not failed.
      def charged_answer(payment, money, purchase:)
        held = payment.metadata[CHARGE_SENT].to_h['capture'] == false
        return success(payment.response_code) unless purchase && held

        capture(money, payment.response_code)
      end

      # With +capture+ Adyen takes the money at once; without, it holds it for a
      # capture request. The answer is authorized by the payment's PSP reference.
      def charge_saved_card(payment, money, source, capture:)
        card = source || payment.source
        return failure(I18n.t('spree.adyen.errors.session_required'), failure_kind: :source_invalid) unless card.is_a?(Spree::CreditCard)
        return failure(I18n.t('spree.adyen.errors.saved_card_required'), failure_kind: :source_invalid) unless chargeable?(payment, card)

        # A retry repeats its own key, so only a new attempt is held back.
        unanswered = unanswered_charge_on_order(payment) unless unanswered_charge?(payment)
        return failure(I18n.t('spree.adyen.errors.charge_unanswered', number: unanswered.number)) if unanswered

        sent = payment.metadata[CHARGE_SENT].to_h
        attempt = { 'attempt' => charge_refusals(payment), 'capture' => capture }
        if sent['attempt'] == attempt['attempt'] && sent['capture'] != capture
          key = sent['capture'] ? 'spree.adyen.errors.charge_sent_as_capture' : 'spree.adyen.errors.charge_sent_as_authorisation'
          return failure(I18n.t(key), outcome_unknown: true)
        end

        # A retry of an unanswered attempt asks for what that attempt asked
        # for, so its repeated key gets Adyen's first answer to the same request.
        amount = sent['attempt'] == attempt['attempt'] && sent['amount'] ? sent['amount'] : adyen_amount(money).stringify_keys
        payment.update_columns(metadata: payment.metadata.merge(CHARGE_SENT => attempt.merge('amount' => amount)))
        body = SpreeAdyen::SavedCardPaymentPresenter.new(payment_method: self, card: card, amount: amount, capture: capture).to_h
        answer = money_moving_call(payment, CHARGE_ACTION, 0) do |client, headers, reference|
          client.checkout.payments_api.payments(body.merge(reference: reference), headers: headers)
        end

        settle_charge(payment, answer, money, amount, capture: capture)
      rescue Spree::Core::AmbiguousGatewayError => e
        # Answered, not raised, so core records the payment as failed and it
        # can be charged again with the same key, but not as Adyen's refusal.
        failure(e.message, outcome_unknown: true)
      rescue StoredPaymentMethodMissing => e
        failure(e.message, failure_kind: :source_invalid)
      rescue Spree::Core::GatewayError => e
        failure(e.message)
      end

      # Checked on every attempt, not only when the payment was added: the
      # order's customer can change, and the customer can remove the card, in
      # between.
      def chargeable?(payment, card)
        card.gateway_payment_profile_id.present? && card.gateway_customer_profile_id.present? &&
          !card.deleted? && card.customer_id.present? && card.customer_id == payment.owner&.customer_id
      end

      # Another failed payment of the order, through any Adyen method of the
      # store, whose last attempt Adyen neither authorised nor refused. A new
      # payment has a new key, so charging it could take the money a second
      # time; retrying the first one cannot.
      def unanswered_charge_on_order(payment)
        return if payment.order_id.nil?

        adyen_methods = SpreeAdyen::Gateway.where(store_id: store_id).select(:id)
        Spree::Payment.where(order_id: payment.order_id, status: 'failed', payment_method_id: adyen_methods).
          where.not(id: payment.id).find { |other| unanswered_charge?(other) }
      end

      def unanswered_charge?(payment)
        sent = payment.metadata[CHARGE_SENT].to_h
        sent['attempt'] == charge_refusals(payment) && PspReference.of(payment).blank?
      end

      def charge_refusals(payment)
        payment.metadata.dig('adyen_refusals', CHARGE_ACTION).to_i
      end

      # Only a refusal is counted, so the next attempt gets a new idempotency
      # key. Any other answer that is not an authorisation keeps the key: a
      # retry then gets the same answer instead of a second charge.
      #
      # A retry of an attempt Adyen never answered repeats its key and gets
      # Adyen's first answer, which says nothing of the capture it was sent
      # with, so a retry asking for the other capture is refused before it is
      # sent: core would record a held payment as captured, or the reverse.
      def settle_charge(payment, answer, money, sent_amount, capture:)
        result = SpreeAdyen::Result.from_payment_details(answer)

        if result.result_code == SpreeAdyen::Result::AUTHORISED && result.psp_reference.present?
          unless authorised_amount?(result, money, sent_amount, capture: capture)
            return failure(amount_mismatch(result, money), outcome_unknown: true)
          end

          payment.update_columns(metadata: payment.metadata.merge('adyen_variant' => result.variant).compact)
          record_charge_reference(payment, result.psp_reference)
          return success(result.psp_reference, reference: result.psp_reference, risk_codes: result.risk_codes)
        end

        code = answer['refusalReasonCode'].to_s
        kind = refusal_failure_kind(code)
        authentication = kind if kind && Spree::PaymentResponse.failure_category(kind) == :action_required
        if SHOPPER_ACTION_CODES.include?(result.result_code) || authentication
          count_refusal(payment, CHARGE_ACTION)
          failure(I18n.t('spree.adyen.errors.shopper_confirmation_required'),
                  failure_kind: authentication || :action_required, reason_code: code)
        elsif REFUSED_CODES.include?(result.result_code)
          count_refusal(payment, CHARGE_ACTION)
          reason = result.refusal_reason.presence || result.result_code
          failure(I18n.t('spree.adyen.errors.charge_refused', reason: reason), failure_kind: kind, reason_code: code)
        else
          failure(I18n.t('spree.adyen.errors.charge_unconfirmed', result: result.result_code.presence || 'no result'), outcome_unknown: true)
        end
      end

      # Adyen holds the money by now, so a reference that cannot be saved is
      # reported and the payment still recorded as authorised. Its response code
      # names it to Adyen instead.
      def record_charge_reference(payment, psp_reference)
        PspReference.record(payment, psp_reference)
      rescue ActiveRecord::RecordInvalid => e
        Rails.error.report(e, handled: true, severity: :error,
                              context: { payment_id: payment.id, psp_reference: psp_reference }, source: 'spree_adyen')
      end

      # A refusal reason code as a failure kind; nil, recorded as declined, for
      # every other code and for a refusal that carries none.
      def refusal_failure_kind(code)
        REFUSAL_FAILURE_KINDS[code.to_s]
      end

      # Adyen authorised what was asked for. A retry asks for its first
      # attempt's amount, which a payment resized in between may exceed: a
      # larger hold is captured only in part, but a larger charge took more
      # than the payment records.
      def authorised_amount?(result, money, sent_amount, capture:)
        return true if result.amount.nil?

        asked = SpreeAdyen::Amounts.from_adyen(sent_amount['value'], sent_amount['currency']).to_d
        return false unless result.amount == asked && result.currency.to_s.casecmp?(sent_amount['currency'].to_s)

        !capture || asked == money.to_d
      end

      def amount_mismatch(result, money)
        I18n.t('spree.adyen.errors.charge_amount_mismatch',
               paid: "#{result.amount.to_s('F')} #{result.currency}",
               expected: "#{money.to_d.to_s('F')} #{money.currency.iso_code}")
      end
    end
  end
end
