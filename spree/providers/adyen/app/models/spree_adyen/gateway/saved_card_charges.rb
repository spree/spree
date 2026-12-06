module SpreeAdyen
  class Gateway < ::Spree::Gateway
    # A saved card charged with no shopper present and no checkout session, as
    # staff do from the admin: Checkout /payments with the card Adyen stores.
    # Adyen's answer settles the payment; its AUTHORISATION webhook carries no
    # session id, so it is never acted on and nothing is counted twice.
    module SavedCardCharges
      extend ActiveSupport::Concern

      CHARGE_ACTION = 'authorise'.freeze
      # On the payment: the attempt last sent to Adyen and its capture setting.
      CHARGE_SENT = 'adyen_charge_sent'.freeze
      REFUSED_CODES = %w[Refused Error Cancelled].freeze
      # Answers asking the shopper to act, which nobody is there to do.
      SHOPPER_ACTION_CODES = %w[RedirectShopper IdentifyShopper ChallengeShopper PresentToShopper].freeze
      # Adyen's refusal reason code for an issuer that wants the shopper authenticated.
      AUTHENTICATION_REQUIRED = '38'.freeze

      def unattended_payments_supported?
        true
      end

      private

      def charged_without_session?(payment)
        payment.response_code.present? && payment.response_code == payment.metadata['adyen_psp_reference']
      end

      # Adyen already holds the authorisation, so the card is not charged
      # again. A purchase of money Adyen only holds asks for its capture, since
      # core records a purchase as captured; a failure Adyen reports later
      # finds the capture by its reference.
      def charged_answer(payment, money, purchase:)
        held = payment.metadata[CHARGE_SENT].to_h['capture'] == false
        return success(payment.response_code) unless purchase && held

        success(payment.response_code, reference: capture(money, payment.response_code).reference)
      rescue Spree::Core::GatewayError => e
        failure(e.message)
      end

      # With +capture+ Adyen takes the money at once; without, it holds it for a
      # capture request. The answer is authorized by the payment's PSP reference.
      def charge_saved_card(payment, money, source, capture:)
        card = source || payment.source
        return failure(I18n.t('spree.adyen.errors.session_required')) unless card.is_a?(Spree::CreditCard)
        return failure(I18n.t('spree.adyen.errors.saved_card_required')) unless chargeable?(payment, card)

        # A retry repeats its own key, so only a new attempt is held back.
        unanswered = unanswered_charge_on_order(payment) unless unanswered_charge?(payment)
        return failure(I18n.t('spree.adyen.errors.charge_unanswered', number: unanswered.number)) if unanswered

        attempt = { 'attempt' => charge_refusals(payment), 'capture' => capture }
        return failure(I18n.t('spree.adyen.errors.charge_capture_changed')) if sent_with_other_capture?(payment, attempt)

        payment.update_columns(metadata: payment.metadata.merge(CHARGE_SENT => attempt))
        body = SpreeAdyen::SavedCardPaymentPresenter.new(
          payment_method: self, card: card, amount: adyen_amount(money), capture: capture
        ).to_h
        answer = money_moving_call(payment, CHARGE_ACTION, 0) do |client, headers, reference|
          client.checkout.payments_api.payments(body.merge(reference: reference), headers: headers)
        end

        settle_charge(payment, answer, money)
      rescue Spree::Core::GatewayError => e
        # Answered, not raised, so core records the payment as failed.
        failure(e.message)
      end

      # Checked on every attempt, not only when the payment was added: the
      # order's customer can change, and the customer can remove the card, in
      # between.
      def chargeable?(payment, card)
        card.gateway_payment_profile_id.present? && card.gateway_customer_profile_id.present? &&
          !card.deleted? && card.customer_id.present? && card.customer_id == payment.owner&.customer_id
      end

      # A retry of an attempt Adyen never answered repeats its key and gets
      # Adyen's first answer, which says nothing of the capture it was sent
      # with: core would record a held payment as captured, or the reverse.
      def sent_with_other_capture?(payment, attempt)
        sent = payment.metadata[CHARGE_SENT].to_h
        sent['attempt'] == attempt['attempt'] && sent['capture'] != attempt['capture']
      end

      # Another failed payment of the order whose last attempt Adyen neither
      # authorised nor refused. A new payment has a new key, so charging it
      # could take the money a second time; retrying the first one cannot.
      def unanswered_charge_on_order(payment)
        return if payment.order_id.nil?

        payments.where(order_id: payment.order_id, status: 'failed').where.not(id: payment.id).find { |other| unanswered_charge?(other) }
      end

      def unanswered_charge?(payment)
        sent = payment.metadata[CHARGE_SENT].to_h
        sent['attempt'] == charge_refusals(payment) && payment.metadata['adyen_psp_reference'].blank?
      end

      def charge_refusals(payment)
        payment.metadata.dig('adyen_refusals', CHARGE_ACTION).to_i
      end

      # Only a refusal is counted, so the next attempt gets a new idempotency
      # key. Any other answer that is not an authorisation keeps the key: a
      # retry then gets the same answer instead of a second charge.
      def settle_charge(payment, answer, money)
        result = SpreeAdyen::Result.from_payment_details(answer)

        if result.result_code == SpreeAdyen::Result::AUTHORISED && result.psp_reference.present?
          return failure(amount_mismatch(result, money)) unless authorised_amount?(result, money)

          payment.update_columns(
            metadata: payment.metadata.merge('adyen_psp_reference' => result.psp_reference, 'adyen_variant' => result.variant).compact
          )
          return success(result.psp_reference, reference: result.psp_reference)
        end

        code = answer['refusalReasonCode'].to_s
        if SHOPPER_ACTION_CODES.include?(result.result_code) || code == AUTHENTICATION_REQUIRED
          count_refusal(payment, CHARGE_ACTION)
          failure(I18n.t('spree.adyen.errors.shopper_confirmation_required'))
        elsif REFUSED_CODES.include?(result.result_code)
          count_refusal(payment, CHARGE_ACTION)
          reason = [result.refusal_reason.presence || result.result_code, code.presence && "(#{code})"].compact.join(' ')
          failure(I18n.t('spree.adyen.errors.charge_refused', reason: reason))
        else
          failure(I18n.t('spree.adyen.errors.charge_unconfirmed', result: result.result_code.presence || 'no result'))
        end
      end

      # A retry after a lost answer returns Adyen's first answer, which a
      # payment resized in between no longer matches.
      def authorised_amount?(result, money)
        return true if result.amount.nil?

        result.amount == money.to_d && result.currency.to_s.casecmp?(money.currency.iso_code)
      end

      def amount_mismatch(result, money)
        I18n.t('spree.adyen.errors.charge_amount_mismatch',
               paid: "#{result.amount.to_s('F')} #{result.currency}",
               expected: "#{money.to_d.to_s('F')} #{money.currency.iso_code}")
      end
    end
  end
end
