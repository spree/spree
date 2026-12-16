module SpreeAdyen
  # The body of POST /payments for a saved card charged with no shopper
  # present: an unscheduled card-on-file payment the merchant starts.
  class SavedCardPaymentPresenter
    # @param payment_method [SpreeAdyen::Gateway]
    # @param card [Spree::CreditCard] holding Adyen's stored payment method id and shopper reference
    # @param amount [Hash] Adyen's amount, in minor units
    # @param capture [Boolean] whether Adyen takes the money at once
    def initialize(payment_method:, card:, amount:, capture:)
      @payment_method = payment_method
      @card = card
      @amount = amount
      @capture = capture
    end

    # @return [Hash]
    def to_h
      body = {
        merchantAccount: payment_method.preferred_merchant_account,
        amount: amount,
        paymentMethod: { type: 'scheme', storedPaymentMethodId: card.gateway_payment_profile_id },
        shopperReference: card.gateway_customer_profile_id,
        shopperInteraction: 'ContAuth',
        recurringProcessingModel: 'UnscheduledCardOnFile',
        # Nobody can finish an authentication, so Adyen declines instead of starting one.
        authenticationData: { attemptAuthentication: 'never' },
        # Required by Adyen on every payment; never used, since nothing redirects.
        returnUrl: payment_method.store.formatted_url_or_custom_domain
      }
      if capture
        # Overrides a capture delay set in the Customer Area, which would leave
        # Adyen holding money Spree records as captured.
        body[:captureDelayHours] = 0
      else
        body[:additionalData] = { manualCapture: 'true' }
      end
      body.merge(SpreeAdyen::ApplicationInfoPresenter.new.to_h)
    end

    private

    attr_reader :payment_method, :card, :amount, :capture
  end
end
