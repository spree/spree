require 'spec_helper'

RSpec.describe SpreeStripe::CreateSource do
  use_record_fixtures

  subject do
    described_class.new(
      customer: customer,
      owner: order,
      stripe_payment_method_id: source_id,
      stripe_payment_method_details: payment_method_details,
      gateway: gateway,
      stripe_billing_details: billing_details
    ).call
  end

  let(:store) { @default_store }
  let(:customer) { spree_customers(:jane) }
  let(:order) { spree_orders(:empty).tap { |order| order.update!(customer: customer) } }
  let!(:gateway) do
    SpreeStripe::Gateway.create!(
      name: 'Stripe 1',
      preferences: { publishable_key: ENV.fetch('STRIPE_PUBLISHABLE_KEY', 'pk_test_1234567890'),
                     secret_key: ENV.fetch('STRIPE_SECRET_KEY', 'sk_test_1234567890') },
      store: store
    )
  end
  let(:source_id) { 'source_id' }

  let(:billing_details) { Stripe::StripeObject.construct_from(name: 'John Snow') }

  let(:payment_method_details) do
    Stripe::StripeObject.construct_from(
      card: Stripe::StripeObject.construct_from(
        brand: 'mastercard',
        checks: Stripe::StripeObject.construct_from(
          address_line1_check: 'unchecked',
          address_postal_code_check: 'unchecked',
          cvc_check: nil
        ),
        country: 'PL',
        exp_month: 11,
        exp_year: 2035,
        fingerprint: 'FZqjhq46SWprIY8i',
        funding: 'debit',
        installments: nil,
        last4: '3522',
        mandate: nil,
        network: 'mastercard',
        three_d_secure: nil,
        wallet: Stripe::StripeObject.construct_from(
          apple_pay: nil,
          dynamic_last4: '3139',
          type: 'apple_pay'
        )
      ),
      type: 'card'
    )
  end

  describe '#call' do
    context 'when there is no customer' do
      let(:customer) { nil }
      let(:order) { spree_orders(:other_empty).tap { |order| order.update!(customer: nil) } }

      it 'creates a source not assigned to any customer' do
        expect { subject }.to change { Spree::CreditCard.count }.by 1
        expect(subject.customer).to be_nil
      end
    end

    context 'when the customer already has a card with the same profile id' do
      let!(:credit_card) do
        Spree::CreditCard.create!(
          name: 'Spree Commerce',
          number: '4111111111111111',
          month: 12,
          year: 1.year.from_now.year,
          verification_value: 123,
          cc_type: 'visa',
          customer: customer,
          payment_method: gateway,
          gateway_payment_profile_id: source_id
        )
      end

      it 'returns the already created card' do
        expect(subject).to eq(credit_card)
      end

      context 'when the card was saved with an earlier charge\'s checks' do
        let!(:credit_card) do
          earlier_checks = { 'address_postal_code_check' => 'pass', 'cvc_check' => 'pass' }
          Spree::CreditCard.create!(
            name: 'Spree Commerce',
            number: '4111111111111111',
            month: 12,
            year: 1.year.from_now.year,
            verification_value: 123,
            cc_type: 'visa',
            customer: customer,
            payment_method: gateway,
            gateway_payment_profile_id: source_id,
            metadata: { 'wallet' => { 'type' => 'apple_pay' }, 'checks' => earlier_checks }
          )
        end

        it 'replaces them with this charge\'s checks' do
          expect(subject.reload.metadata).to eq(
            'wallet' => { 'type' => 'apple_pay' },
            'checks' => { 'address_line1_check' => 'unchecked', 'address_postal_code_check' => 'unchecked', 'cvc_check' => nil }
          )
        end
      end

      context 'when that card belongs to another payment method' do
        let!(:credit_card) do
          Spree::CreditCard.create!(
            payment_method: spree_payment_methods(:credit_card),
            name: 'Spree Commerce',
            number: '4111111111111111',
            month: 12,
            year: 1.year.from_now.year,
            verification_value: 123,
            cc_type: 'visa',
            customer: customer,
            gateway_payment_profile_id: source_id
          )
        end
        let!(:gateway_customer) do
          Spree::GatewayCustomer.create!(
            profile_id: 'cus_1',
            customer: customer,
            payment_method: gateway
          )
        end

        it 'creates a new card for this payment method' do
          expect(subject).not_to eq(credit_card)
          expect(subject.payment_method).to eq(gateway)
        end
      end
    end

    context 'when the customer has no card yet' do
      let!(:gateway_customer) { Spree::GatewayCustomer.create!(profile_id: 'cus_2', customer: customer, payment_method: gateway) }

      it 'creates a new source' do
        expect { subject }.to change { customer.credit_cards.count }.by 1

        expect(subject.month).to eq 11
        expect(subject.year).to eq 2035
        expect(subject.last_digits).to eq '3522'
        expect(subject.fingerprint).to eq 'FZqjhq46SWprIY8i'
        expect(subject.gateway_payment_profile_id).to eq source_id
        expect(subject.customer).to eq customer
        expect(subject.brand).to eq 'master'
        expect(subject.payment_method).to eq gateway
        expect(subject.gateway_customer).to eq gateway_customer
        expect(subject.gateway_customer_profile_id).to eq gateway_customer.profile_id
        expect(subject.name).to eq 'John Snow'
        expect(subject.metadata).to eq(
          'wallet' => { 'type' => 'apple_pay' },
          'checks' => {
            'address_line1_check' => 'unchecked',
            'address_postal_code_check' => 'unchecked',
            'cvc_check' => nil
          }
        )
      end
    end

    context 'deduplicating the same physical card by fingerprint' do
      let(:source_id) { 'pm_new' }
      let!(:gateway_customer) { Spree::GatewayCustomer.create!(profile_id: 'cus_3', customer: customer, payment_method: gateway) }

      context 'when the same card is presented again with a new gateway_payment_profile_id' do
        let!(:existing_card) do
          Spree::CreditCard.create!(
            name: 'Spree Commerce',
            number: '4111111111111111',
            verification_value: 123,
            customer: customer,
            payment_method: gateway,
            gateway_payment_profile_id: 'pm_old',
            fingerprint: 'FZqjhq46SWprIY8i',
            month: 11,
            year: 2035,
            cc_type: 'master'
          )
        end

        it 'reuses the existing card instead of creating a duplicate' do
          expect { subject }.not_to change { Spree::CreditCard.count }
          expect(subject).to eq(existing_card)
        end

        it 'leaves the existing gateway_payment_profile_id untouched' do
          subject
          expect(existing_card.reload.gateway_payment_profile_id).to eq('pm_old')
        end
      end

      context 'when a genuinely different card is presented (different fingerprint, same last4)' do
        let!(:existing_card) do
          Spree::CreditCard.create!(
            name: 'Spree Commerce',
            number: '4111111111111111',
            verification_value: 123,
            customer: customer,
            payment_method: gateway,
            gateway_payment_profile_id: 'pm_old',
            fingerprint: 'someOtherFingerprint',
            month: 11,
            year: 2035,
            cc_type: 'master'
          )
        end

        it 'creates a new card' do
          expect { subject }.to change { customer.credit_cards.count }.by 1
        end
      end

      context 'when the same card number is reissued with a new expiry' do
        let!(:existing_card) do
          Spree::CreditCard.create!(
            name: 'Spree Commerce',
            number: '4111111111111111',
            verification_value: 123,
            customer: customer,
            payment_method: gateway,
            gateway_payment_profile_id: 'pm_old',
            fingerprint: 'FZqjhq46SWprIY8i',
            month: 12,
            year: 2040,
            cc_type: 'master'
          )
        end

        it 'creates a new card' do
          expect { subject }.to change { customer.credit_cards.count }.by 1
        end
      end

      context 'when the incoming card has no fingerprint' do
        let(:payment_method_details) do
          Stripe::StripeObject.construct_from(
            card: Stripe::StripeObject.construct_from(
              brand: 'mastercard',
              checks: nil,
              exp_month: 11,
              exp_year: 2035,
              fingerprint: nil,
              last4: '3522',
              wallet: nil
            ),
            type: 'card'
          )
        end

        let!(:existing_card) do
          Spree::CreditCard.create!(
            name: 'Spree Commerce',
            number: '4111111111111111',
            verification_value: 123,
            customer: customer,
            payment_method: gateway,
            gateway_payment_profile_id: 'pm_old',
            fingerprint: nil,
            month: 11,
            year: 2035,
            cc_type: 'master'
          )
        end

        it 'creates a new card' do
          expect { subject }.to change { customer.credit_cards.count }.by 1
        end
      end
    end

    context 'when the source is klarna' do
      let(:payment_method_details) do
        Stripe::StripeObject.construct_from(
          klarna: Stripe::StripeObject.construct_from(
            payment_method_category: 'pay_in_installments',
            preferred_locale: 'en-US'
          ),
          type: 'klarna'
        )
      end

      it 'creates a Klarna source' do
        expect(subject).to be_a(SpreeStripe::PaymentSources::Klarna)
      end
    end

    context 'when the source is afterpay_clearpay' do
      let(:payment_method_details) { Stripe::StripeObject.construct_from(type: 'afterpay_clearpay') }

      it 'creates an AfterPay source' do
        expect(subject).to be_a(SpreeStripe::PaymentSources::AfterPay)
      end
    end

    context 'when the source is sepa_debit' do
      let(:payment_method_details) { Stripe::StripeObject.construct_from(type: 'sepa_debit') }

      it 'creates a SepaDebit source' do
        expect(subject).to be_a(SpreeStripe::PaymentSources::SepaDebit)
      end
    end

    context 'when the source is customer_balance' do
      let(:payment_method_details) { Stripe::StripeObject.construct_from(type: 'customer_balance') }

      it 'creates a BankTransfer source' do
        expect(subject).to be_a(SpreeStripe::PaymentSources::BankTransfer)
      end
    end

    context 'when the source is us_bank_account' do
      let(:payment_method_details) { Stripe::StripeObject.construct_from(type: 'us_bank_account') }

      it 'creates a BankTransfer source' do
        expect(subject).to be_a(SpreeStripe::PaymentSources::BankTransfer)
      end
    end

    context 'when the source is p24' do
      let(:payment_method_details) do
        Stripe::StripeObject.construct_from(
          p24: Stripe::StripeObject.construct_from(
            bank: 'ing',
            reference: 'P24-N01-101-101 R751406491',
            verified_name: 'Jenny Rosen'
          ),
          type: 'p24'
        )
      end

      it 'creates a Przelewy24 source' do
        expect(subject).to be_a(SpreeStripe::PaymentSources::Przelewy24)
        expect(subject.bank).to eq 'ing'
      end
    end

    context 'when the source is alipay' do
      let(:payment_method_details) do
        Stripe::StripeObject.construct_from(
          alipay: Stripe::StripeObject.construct_from(fingerprint: nil, transaction_id: nil),
          type: 'alipay'
        )
      end

      it 'creates an Alipay source' do
        expect(subject).to be_a(SpreeStripe::PaymentSources::Alipay)
      end
    end

    context 'when the source is affirm' do
      let(:payment_method_details) { Stripe::StripeObject.construct_from(type: 'affirm') }

      it 'creates an Affirm source' do
        expect(subject).to be_a(SpreeStripe::PaymentSources::Affirm)
      end
    end

    context 'when the source is ideal' do
      let(:payment_method_details) do
        Stripe::StripeObject.construct_from(
          ideal: Stripe::StripeObject.construct_from(
            bank: 'rabobank',
            bic: 'RABONL2U',
            generated_sepa_debit: nil,
            generated_sepa_debit_mandate: nil,
            iban_last4: '5264',
            verified_name: 'Jenny Rosen'
          ),
          type: 'ideal'
        )
      end

      it 'creates an Ideal source' do
        expect(subject).to be_a(SpreeStripe::PaymentSources::Ideal)
        expect(subject.bank).to eq 'rabobank'
        expect(subject.last4).to eq '5264'
      end
    end

    context 'when the source is link' do
      let(:payment_method_details) do
        Stripe::StripeObject.construct_from(link: Stripe::StripeObject.new, type: 'link')
      end

      it 'creates a Link source' do
        expect(subject).to be_a(SpreeStripe::PaymentSources::Link)
      end
    end

    context 'when the source is blik' do
      let(:payment_method_details) do
        Stripe::StripeObject.construct_from(blik: Stripe::StripeObject.construct_from(buyer_id: nil), type: 'blik')
      end

      it 'creates a Blik source' do
        expect(subject).to be_a(SpreeStripe::PaymentSources::Blik)
        expect(subject).to have_attributes(api_type: 'blik', display_name: 'BLIK', gateway_payment_profile_id: source_id)
      end
    end

    {
      'bancontact' => SpreeStripe::PaymentSources::Bancontact,
      'eps' => SpreeStripe::PaymentSources::Eps,
      'twint' => SpreeStripe::PaymentSources::Twint,
      'mb_way' => SpreeStripe::PaymentSources::MbWay,
      'revolut_pay' => SpreeStripe::PaymentSources::RevolutPay,
      'mobilepay' => SpreeStripe::PaymentSources::Mobilepay
    }.each do |stripe_type, source_class|
      context "when the source is #{stripe_type}" do
        let(:payment_method_details) { Stripe::StripeObject.construct_from(type: stripe_type) }

        it "creates a #{source_class.name.demodulize} source, named as Stripe names it" do
          expect(subject).to be_a(source_class)
          expect(subject.api_type).to eq(stripe_type)
        end
      end
    end

    context 'when the source is of an unknown type' do
      let(:payment_method_details) { Stripe::StripeObject.construct_from(type: 'some_future_method') }

      it 'creates a generic PaymentSource' do
        expect(subject).to be_a(Spree::PaymentSource)
        expect(subject.gateway_payment_profile_id).to eq source_id
        expect(subject.payment_method).to eq gateway
      end

      it "keeps Stripe's name for it" do
        expect(subject.reload).to have_attributes(api_type: 'some_future_method', display_name: 'Some Future Method')
      end
    end
  end
end
