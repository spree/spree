module Spree
  # Stored under this name in `type` columns since 5.x, so it is kept.
  class PaymentSessions::Adyen < PaymentSession
    # On a payment Adyen has received but not authorised: it cannot be captured yet.
    AWAITING_AUTHORISATION = 'adyen_awaiting_authorisation'.freeze
    # On a payment authorised after its order was placed, until the held
    # capture refused at placement has been asked for again.
    CAPTURE_DUE = 'adyen_capture_due'.freeze

    # @return [String, nil] what Drop-in loads the session with
    def session_data
      external_data&.dig('session_data')
    end

    # Whether Spree made the session payable; after that its amount is fixed.
    def payable?
      ActiveModel::Type::Boolean.new.cast(external_data&.dig('payable')) || false
    end

    # What the session asked Adyen for at creation, so a webhook is mapped by
    # it rather than by the method's setting when the webhook arrives.
    def manual_capture?
      ActiveModel::Type::Boolean.new.cast(external_data&.dig('manual_capture')) || false
    end

    # Nothing reaches the webhook path to build it from, so the source is
    # attached by apply_settlement_metadata from the report instead.
    def payment_source_for_settlement
      nil
    end

    # The authorisation Adyen sends for a payment it had only received settles
    # the same payment, which then becomes capturable. It names the method a
    # pending result may have left out, and the capture is marked due when the
    # order is already placed, since its order.placed capture was refused.
    def find_or_create_payment!(metadata = {})
      payment = super
      result = SpreeAdyen::Result.from_h(metadata)
      record_card_checks(payment, result)
      return payment unless payment&.metadata&.key?(AWAITING_AUTHORISATION) && result.authorised?

      updated = payment.metadata.except(AWAITING_AUTHORISATION)
      updated['adyen_variant'] = result.variant if updated['adyen_variant'].blank? && result.variant.present?
      updated[CAPTURE_DUE] = true if owner.is_a?(Spree::Order) && owner.completed?
      payment.update!(metadata: updated)
      payment
    end

    # Records the PSP reference, the variant and the card checks, and attaches
    # the source the report describes. Never merges the raw report.
    #
    # @param payment [Spree::Payment] unsaved
    # @param metadata [Hash] SpreeAdyen::Result#to_h
    def apply_settlement_metadata(payment, metadata)
      result = SpreeAdyen::Result.from_h(metadata)
      SpreeAdyen::PspReference.record(payment, result.psp_reference)
      payment.metadata = payment.metadata.merge(
        'adyen_variant' => result.variant,
        AWAITING_AUTHORISATION => (true if result.pending? && !result.authorised?)
      ).compact
      payment.assign_attributes(result.risk_codes)
      payment.source = settlement_source(result)
    end

    # Only a payment Adyen had received and not yet authorised.
    def refused_payment?(payment, metadata)
      payment.metadata.to_h.key?(AWAITING_AUTHORISATION) && super
    end

    # Any refusal not under this session's payment's PSP reference: the
    # shopper may have been refused, then paid in the same session.
    def refused_attempt_reference(metadata)
      reference = metadata.to_h['reference'].presence
      return if reference.nil?

      payment = own_payment
      return if payment && SpreeAdyen::PspReference.of(payment) == reference

      reference
    end

    # The PSP reference, written on the capture event of a payment that settles
    # as captured, so a late CAPTURE_FAILED finds it.
    def capture_reference_for_settlement(payment)
      SpreeAdyen::PspReference.of(payment)
    end

    private

    # The shopper's return can create the payment from a session result that
    # carries no checks, before the authorisation webhook that does.
    # Only blanks are filled, so a check already recorded is never replaced.
    def record_card_checks(payment, result)
      return if payment.nil? || SpreeAdyen::PspReference.of(payment) != result.psp_reference

      codes = result.risk_codes.compact
      codes = codes.except(:avs_response) if payment.avs_response.present?
      codes = codes.except(:cvv_response_code, :cvv_response_message) if payment.cvv_response_code.present?
      payment.update!(codes) if codes.present?
    end

    def saves_card?(result)
      result.stored_payment_method_id.present? && customer.present? && customer_profile_attached?
    end

    def settlement_source(result)
      return if result.psp_reference.blank?

      if SpreeAdyen::Variants.card?(result.variant)
        return payment_method.credit_card_from(result, customer: customer) if saves_card?(result)

        return SpreeAdyen::PaymentSources::Card.create!(
          payment_method: payment_method, customer: customer, gateway_payment_profile_id: result.psp_reference,
          adyen_variant: result.variant, brand: SpreeAdyen::Variants.card_brand(result.variant),
          last_digits: result.card_summary, wallet: SpreeAdyen::Variants.wallet(result.variant)
        )
      end

      SpreeAdyen::Variants.source_class(result.variant).create!(
        payment_method: payment_method, customer: customer, gateway_payment_profile_id: result.psp_reference,
        adyen_variant: result.variant
      )
    end
  end
end
