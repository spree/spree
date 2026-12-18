module SpreeStripe
  # Maps a Stripe payment method onto the matching Spree payment source.
  class CreateSource
    def initialize(stripe_payment_method_details:, stripe_payment_method_id:, gateway:, stripe_billing_details:, owner: nil, customer: nil)
      @stripe_payment_method_details = stripe_payment_method_details
      @stripe_payment_method_id = stripe_payment_method_id
      @gateway = gateway
      @customer = customer || owner&.customer
      @stripe_billing_details = stripe_billing_details
      @owner = owner
    end

    # @return [Spree::PaymentSource]
    def call
      case stripe_payment_method_details.type
      when 'card'
        find_or_create_credit_card
      when 'klarna'
        SpreeStripe::PaymentSources::Klarna.create!(source_params)
      when 'afterpay_clearpay'
        SpreeStripe::PaymentSources::AfterPay.create!(source_params)
      when 'sepa_debit'
        SpreeStripe::PaymentSources::SepaDebit.create!(source_params)
      when 'p24'
        SpreeStripe::PaymentSources::Przelewy24.create!(source_params.merge(bank: stripe_payment_method_details.p24.bank))
      when 'ideal'
        SpreeStripe::PaymentSources::Ideal.create!(
          source_params.merge(
            bank: stripe_payment_method_details.ideal.bank,
            last4: stripe_payment_method_details.ideal.iban_last4
          )
        )
      when 'alipay'
        SpreeStripe::PaymentSources::Alipay.create!(source_params)
      when 'link'
        SpreeStripe::PaymentSources::Link.create!(source_params)
      when 'affirm'
        SpreeStripe::PaymentSources::Affirm.create!(source_params)
      when 'customer_balance', 'us_bank_account'
        SpreeStripe::PaymentSources::BankTransfer.create!(source_params)
      when 'blik'
        SpreeStripe::PaymentSources::Blik.create!(source_params)
      when 'bancontact'
        SpreeStripe::PaymentSources::Bancontact.create!(source_params)
      when 'eps'
        SpreeStripe::PaymentSources::Eps.create!(source_params)
      when 'twint'
        SpreeStripe::PaymentSources::Twint.create!(source_params)
      when 'mb_way'
        SpreeStripe::PaymentSources::MbWay.create!(source_params)
      when 'revolut_pay'
        SpreeStripe::PaymentSources::RevolutPay.create!(source_params)
      when 'mobilepay'
        SpreeStripe::PaymentSources::Mobilepay.create!(source_params)
      else
        # No source class yet: keep Stripe's name for it, so the API still says what was paid with.
        Spree::PaymentSource.create!(source_params.merge(provider_kind: stripe_payment_method_details.type))
      end
    end

    private

    attr_reader :gateway, :customer, :stripe_payment_method_details, :stripe_payment_method_id,
                :stripe_billing_details, :owner

    def find_or_create_credit_card
      if customer
        saved_card = customer.credit_cards.where(payment_method: gateway).
                     find_by(gateway_payment_profile_id: stripe_payment_method_id) || match_credit_card_by_fingerprint
        return with_latest_checks(saved_card) if saved_card
      end

      Spree::CreditCard.create!(credit_card_params)
    end

    # The payment created from a saved card reads its checks
    # (Gateway#risk_codes_for), so they must be this charge's, not the ones
    # from when the card was first used.
    def with_latest_checks(credit_card)
      checks = stripe_payment_method_details.card&.checks
      # A column write: a card saved before deduplication would fail its
      # fingerprint validation, and with it the settlement.
      credit_card.update_columns(metadata: credit_card.metadata.merge('checks' => checks.to_hash.deep_stringify_keys)) if checks
      credit_card
    end

    # Stripe issues a fresh PaymentMethod id every time a card is entered, even
    # for the same physical card, so matching on the profile id alone would save
    # a duplicate. The card fingerprint is stable, so match on it plus expiry.
    #
    # @return [Spree::CreditCard, nil]
    def match_credit_card_by_fingerprint
      card = stripe_payment_method_details.card
      return if card.fingerprint.blank?

      customer.credit_cards.
        where(payment_method: gateway).
        by_fingerprint(card.fingerprint, card.exp_month, card.exp_year).
        order(created_at: :desc).
        first
    end

    def credit_card_params
      card_details = stripe_payment_method_details.card
      gateway_customer = gateway.fetch_or_create_customer(customer: customer, order: owner)

      {
        customer: customer,
        gateway_customer: gateway_customer,
        payment_method: gateway,
        gateway_customer_profile_id: gateway_customer&.profile_id,
        gateway_payment_profile_id: stripe_payment_method_id,
        fingerprint: card_details.fingerprint,
        name: stripe_billing_details&.name,
        month: card_details.exp_month,
        year: card_details.exp_year,
        last_digits: card_details.last4,
        brand: card_details.brand,
        metadata: {
          checks: card_details&.checks,
          wallet: { type: card_details&.wallet&.type }
        }
      }
    end

    def source_params
      {
        gateway_payment_profile_id: stripe_payment_method_id,
        payment_method: gateway
      }
    end
  end
end
