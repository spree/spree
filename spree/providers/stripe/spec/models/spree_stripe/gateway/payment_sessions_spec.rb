require 'spec_helper'

RSpec.describe SpreeStripe::Gateway::PaymentSessions do
  use_record_fixtures

  let(:store) { @default_store }
  let(:customer) { spree_customers(:jane) }
  let(:order) { spree_orders(:draft).tap { |order| order.update!(customer: customer) } }
  let(:gateway) do
    SpreeStripe::Gateway.create!(
      name: 'Stripe 1',
      preferences: { publishable_key: ENV.fetch('STRIPE_PUBLISHABLE_KEY', 'pk_test_1234567890'),
                     secret_key: ENV.fetch('STRIPE_SECRET_KEY', 'sk_test_1234567890') },
      store: store
    )
  end

  let(:gateway_customer) { instance_double(Spree::GatewayCustomer, profile_id: 'cus_test_123') }
  let(:pi_response) do
    Spree::PaymentResponse.new(
      true, nil,
      { 'client_secret' => 'pi_secret_abc' },
      authorization: 'pi_new_intent_123'
    )
  end
  let(:ephemeral_key_response) do
    Spree::PaymentResponse.new(
      true, nil,
      { 'secret' => 'ek_test_secret' },
      authorization: 'ek_test_secret'
    )
  end

  before do
    allow(gateway).to receive(:fetch_or_create_customer).and_return(gateway_customer)
    allow(gateway).to receive(:create_payment_intent).and_return(pi_response)
    allow(gateway).to receive(:create_ephemeral_key).and_return(ephemeral_key_response)
  end

  def session_for(owner, **attributes)
    Spree::PaymentSessions::Stripe.create!(
      cart: (owner if owner.is_a?(Spree::Cart)),
      order: (owner if owner.is_a?(Spree::Order)),
      payment_method: gateway,
      amount: owner.total,
      currency: owner.currency,
      external_id: "pi_test_#{SecureRandom.hex(12)}",
      external_data: { 'client_secret' => 'pi_secret_123' },
      **attributes
    )
  end

  describe '#create_payment_session' do
    subject { gateway.create_payment_session(order: order) }

    it 'creates a Stripe PaymentIntent' do
      expect(gateway).to receive(:create_payment_intent).with(
        order.display_total.cents, order,
        payment_method_id: nil,
        customer_profile_id: 'cus_test_123',
        save_for_unattended_payments: false
      ).and_return(pi_response)
      subject
    end

    it 'creates an ephemeral key' do
      expect(gateway).to receive(:create_ephemeral_key).with('cus_test_123')
      subject
    end

    it 'persists a PaymentSessions::Stripe record' do
      session = subject
      expect(session).to be_a(Spree::PaymentSessions::Stripe)
      expect(session).to be_persisted
      expect(session.external_id).to eq('pi_new_intent_123')
      expect(session.status).to eq('pending')
      expect(session.owner).to eq(order)
      expect(session.payment_method).to eq(gateway)
    end

    it 'stores client_secret and ephemeral_key_secret in external_data' do
      session = subject
      expect(session.external_data['client_secret']).to eq('pi_secret_abc')
      expect(session.external_data['ephemeral_key_secret']).to eq('ek_test_secret')
    end

    it 'stores customer_external_id' do
      session = subject
      expect(session.customer_external_id).to eq('cus_test_123')
    end

    it 'raises a GatewayError when amount is zero' do
      allow(order).to receive(:total_minus_store_credits).and_return(0)
      expect { subject }.to raise_error(Spree::Core::GatewayError, I18n.t('spree.stripe.payment_session_errors.zero_amount'))
    end

    context 'when the owner is a cart' do
      subject { gateway.create_payment_session(order: cart) }

      let(:cart) { spree_carts(:filled).tap { |cart| cart.update!(customer: customer) } }

      it 'assigns the cart as the owner' do
        session = subject
        expect(session.owner).to eq(cart)
        expect(session.cart).to eq(cart)
        expect(session.order).to be_nil
      end
    end

    context 'when the source will be charged with no buyer present' do
      subject { gateway.create_payment_session(order: order, save_for_unattended_payments: true) }

      it 'asks Stripe to save whatever the buyer pays with for off-session charges' do
        allow(gateway).to receive(:create_payment_intent).and_call_original
        expect(Stripe::PaymentIntent).to receive(:create).
          with(hash_including(setup_future_usage: 'off_session'), anything).
          and_return(Stripe::StripeObject.construct_from(id: 'pi_unattended', client_secret: 'pi_secret'))

        expect(subject).to be_persisted
      end

      it 'refuses a guest, who has no Stripe customer to keep the card on' do
        order.update_columns(customer_id: nil)

        expect { subject }.to raise_error(
          Spree::Core::GatewayError, I18n.t('spree.stripe.payment_session_errors.customer_required_for_unattended_payments')
        )
        expect(gateway).not_to have_received(:create_payment_intent)
      end
    end

    context 'with a custom amount' do
      subject { gateway.create_payment_session(order: order, amount: 50.0) }

      it 'uses the provided amount' do
        expect(gateway).to receive(:create_payment_intent).with(
          5000, order,
          payment_method_id: nil,
          customer_profile_id: 'cus_test_123',
          save_for_unattended_payments: false
        ).and_return(pi_response)
        session = subject
        expect(session.amount).to eq(50.0)
      end
    end

    context 'with external_data containing stripe_payment_method_id' do
      subject { gateway.create_payment_session(order: order, external_data: { stripe_payment_method_id: 'pm_card_visa' }) }

      it 'passes payment_method_id to create_payment_intent' do
        expect(gateway).to receive(:create_payment_intent).with(
          anything, order,
          payment_method_id: 'pm_card_visa',
          customer_profile_id: 'cus_test_123',
          save_for_unattended_payments: false
        ).and_return(pi_response)
        subject
      end

      it 'stores stripe_payment_method_id in external_data' do
        session = subject
        expect(session.external_data['stripe_payment_method_id']).to eq('pm_card_visa')
      end
    end

    context 'without a customer' do
      before do
        allow(gateway).to receive(:fetch_or_create_customer).and_return(nil)
      end

      it 'does not create an ephemeral key' do
        expect(gateway).not_to receive(:create_ephemeral_key)
        subject
      end

      it 'creates the session without customer data' do
        session = subject
        expect(session.customer_external_id).to be_nil
      end
    end

    context 'when the cart already has an open session' do
      let!(:earlier) { session_for(order, external_id: 'pi_earlier_123') }

      before do
        allow(gateway).to receive(:retrieve_payment_intent).with('pi_earlier_123').
          and_return(Stripe::StripeObject.construct_from(id: 'pi_earlier_123', status: 'requires_payment_method'))
        allow(gateway).to receive(:cancel_payment_intent)
      end

      it 'cancels it only after the new intent is created' do
        expect(gateway).to receive(:create_payment_intent).ordered.and_return(pi_response)
        expect(gateway).to receive(:cancel_payment_intent).with('pi_earlier_123').ordered

        expect(subject).to be_persisted
        expect(earlier.reload.status).to eq('canceled')
      end

      it 'leaves it payable when Stripe refuses the new intent' do
        allow(gateway).to receive(:create_payment_intent).and_raise(Spree::Core::GatewayError, 'Stripe is down')

        expect { subject }.to raise_error(Spree::Core::GatewayError, 'Stripe is down')
        expect(gateway).not_to have_received(:cancel_payment_intent)
        expect(earlier.reload.status).to eq('pending')
      end

      context 'and Stripe authorized it while the new intent was being created' do
        before do
          allow(gateway).to receive(:retrieve_payment_intent).with('pi_earlier_123').
            and_return(
              Stripe::StripeObject.construct_from(id: 'pi_earlier_123', status: 'requires_payment_method'),
              Stripe::StripeObject.construct_from(id: 'pi_earlier_123', status: 'requires_capture', capture_method: 'manual', payment_method: { type: 'card' })
            )
        end

        it 'fails without canceling it, and cancels the new intent' do
          expect { subject }.to raise_error(Spree::Core::PaymentInProgressError)

          expect(gateway).not_to have_received(:cancel_payment_intent).with('pi_earlier_123')
          expect(gateway).to have_received(:cancel_payment_intent).with('pi_new_intent_123')
          expect(earlier.reload.status).to eq('pending')
          expect(order.payment_sessions.where(external_id: 'pi_new_intent_123')).to be_empty
        end
      end

      context 'and Stripe accepted it after it was read again, before the cancel' do
        before do
          allow(gateway).to receive(:cancel_payment_intent).with('pi_earlier_123').
            and_raise(Stripe::InvalidRequestError.new('You cannot cancel this PaymentIntent because it has a status of succeeded.', nil))
          allow(gateway).to receive(:retrieve_payment_intent).with('pi_earlier_123').
            and_return(
              Stripe::StripeObject.construct_from(id: 'pi_earlier_123', status: 'requires_payment_method'),
              Stripe::StripeObject.construct_from(id: 'pi_earlier_123', status: 'requires_payment_method'),
              Stripe::StripeObject.construct_from(id: 'pi_earlier_123', status: 'succeeded', payment_method: { type: 'card' })
            )
        end

        it 'fails, keeps the earlier session, and cancels the new intent' do
          expect { subject }.to raise_error(Spree::Core::PaymentInProgressError)

          expect(gateway).to have_received(:cancel_payment_intent).with('pi_new_intent_123')
          expect(earlier.reload.status).to eq('pending')
          expect(order.payment_sessions.where(external_id: 'pi_new_intent_123')).to be_empty
        end
      end
    end

    # SANDBOX-V2-24: a client named a payment method that is not the cart's.
    context 'when Stripe refuses the payment method the client named' do
      subject { gateway.create_payment_session(order: order, external_data: { stripe_payment_method_id: 'pm_1FOREIGNfakeCardId123' }) }

      let!(:earlier) { session_for(order, external_id: 'pi_earlier_123') }

      before do
        allow(gateway).to receive(:retrieve_payment_intent).with('pi_earlier_123').
          and_return(Stripe::StripeObject.construct_from(id: 'pi_earlier_123', status: 'requires_payment_method'))
        allow(gateway).to receive(:cancel_payment_intent)
        allow(gateway).to receive(:create_payment_intent).and_call_original
        allow(Stripe::PaymentIntent).to receive(:create).
          and_raise(Stripe::InvalidRequestError.new("No such PaymentMethod: 'pm_1FOREIGNfakeCardId123'", 'payment_method', code: 'resource_missing'))
      end

      it 'answers with an unsaved session carrying the refusal' do
        session = subject

        expect(session).not_to be_persisted
        expect(session.errors.details[:base]).to include(a_hash_including(error: :payment_method_rejected))
        expect(session.errors.full_messages).to include(I18n.t('spree.stripe.payment_session_errors.payment_method_rejected'))
      end

      it "leaves the shopper's open session payable" do
        subject

        expect(gateway).not_to have_received(:cancel_payment_intent)
        expect(earlier.reload.status).to eq('pending')
      end
    end

    context 'when Stripe refuses the intent for another reason' do
      before do
        allow(gateway).to receive(:create_payment_intent).and_call_original
        allow(Stripe::PaymentIntent).to receive(:create).
          and_raise(Stripe::InvalidRequestError.new('Amount must be at least 50 cents', 'amount'))
      end

      it 'raises a gateway error' do
        expect { subject }.to raise_error(Spree::Core::GatewayError, 'Amount must be at least 50 cents')
      end
    end
  end

  describe '#cancel_payment_session' do
    let(:payment_session) { session_for(order, external_id: 'pi_unused_123') }

    it 'cancels the intent and the session' do
      expect(gateway).to receive(:cancel_payment_intent).with('pi_unused_123')

      gateway.cancel_payment_session(payment_session: payment_session)

      expect(payment_session.reload.status).to eq('canceled')
    end

    context 'when Stripe refuses' do
      before do
        allow(gateway).to receive(:cancel_payment_intent).
          and_raise(Stripe::InvalidRequestError.new("You cannot cancel this PaymentIntent because it has a status of #{status}.", nil))
        allow(gateway).to receive(:retrieve_payment_intent).with('pi_unused_123').
          and_return(Stripe::StripeObject.construct_from(id: 'pi_unused_123', status: status, payment_method: { type: 'card' }))
      end

      let(:status) { 'succeeded' }

      it 'raises and leaves the session pending while its money stands' do
        expect { gateway.cancel_payment_session(payment_session: payment_session) }.to raise_error(Spree::Core::PaymentInProgressError)
        expect(payment_session.reload.status).to eq('pending')
      end

      context 'though the intent is still unpaid' do
        let(:status) { 'requires_payment_method' }

        it 'raises without calling the payment in progress' do
          expect { gateway.cancel_payment_session(payment_session: payment_session) }.
            to raise_error(an_instance_of(Spree::Core::GatewayError))
          expect(payment_session.reload.status).to eq('pending')
        end
      end

      context 'because the intent was already canceled' do
        let(:status) { 'canceled' }

        it 'cancels the session' do
          gateway.cancel_payment_session(payment_session: payment_session)

          expect(payment_session.reload.status).to eq('canceled')
        end
      end

      context 'and the follow-up read cannot reach Stripe' do
        before do
          allow(gateway).to receive(:retrieve_payment_intent).with('pi_unused_123').
            and_raise(Stripe::APIConnectionError, 'timed out')
        end

        it 'raises the timeout instead of a refusal' do
          expect { gateway.cancel_payment_session(payment_session: payment_session) }.
            to raise_error(Stripe::APIConnectionError)
          expect(payment_session.reload.status).to eq('pending')
        end
      end

      context 'and the follow-up read is rejected before Stripe looks at the intent' do
        before do
          allow(gateway).to receive(:retrieve_payment_intent).with('pi_unused_123').
            and_raise(Stripe::AuthenticationError, 'Invalid API Key provided')
        end

        it 'raises that error instead of a refusal' do
          expect { gateway.cancel_payment_session(payment_session: payment_session) }.
            to raise_error(Stripe::AuthenticationError)
          expect(payment_session.reload.status).to eq('pending')
        end
      end
    end

    context 'when Stripe cannot be asked' do
      [
        [Stripe::APIConnectionError, 'timed out'],
        [Stripe::RateLimitError, 'rate limit'],
        [Stripe::APIError, 'internal error'],
        [Stripe::AuthenticationError, 'Invalid API Key provided'],
        [Stripe::PermissionError, 'The provided key does not have the required permissions']
      ].each do |error_class, message|
        it "raises #{error_class} and leaves the session pending" do
          allow(gateway).to receive(:cancel_payment_intent).and_raise(error_class, message)

          expect { gateway.cancel_payment_session(payment_session: payment_session) }.to raise_error(error_class)
          expect(payment_session.reload.status).to eq('pending')
        end
      end
    end
  end

  describe '#update_payment_session' do
    let(:payment_session) do
      session_for(order, amount: 20.0, external_id: 'pi_existing_123', external_data: { 'client_secret' => 'pi_secret_old' })
    end

    before do
      allow(gateway).to receive(:update_payment_intent)
    end

    it 'calls update_payment_intent on Stripe' do
      expect(gateway).to receive(:update_payment_intent).with(
        'pi_existing_123', 3000, payment_session.currency, order, nil
      )
      gateway.update_payment_session(payment_session: payment_session, amount: BigDecimal('30'))
    end

    it 'updates the session amount' do
      gateway.update_payment_session(payment_session: payment_session, amount: BigDecimal('30'))
      expect(payment_session.reload.amount).to eq(30.0)
    end

    context 'when Stripe refuses the payment method the client named' do
      before do
        allow(gateway).to receive(:update_payment_intent).and_call_original
        allow(Stripe::PaymentIntent).to receive(:update).
          and_raise(Stripe::InvalidRequestError.new("No such PaymentMethod: 'pm_foreign'", 'payment_method', code: 'resource_missing'))
      end

      it 'adds the refusal to the session and leaves it unchanged' do
        gateway.update_payment_session(
          payment_session: payment_session,
          external_data: { stripe_payment_method_id: 'pm_foreign' }
        )

        expect(payment_session.errors.details[:base]).to include(a_hash_including(error: :payment_method_rejected))
        expect(payment_session.reload.external_data).not_to have_key('stripe_payment_method_id')
      end
    end

    context 'when Stripe refuses because the intent was canceled elsewhere' do
      let(:refusal) do
        Stripe::InvalidRequestError.new(
          "This PaymentIntent's amount could not be updated because it has a status of canceled.",
          nil, code: 'payment_intent_unexpected_state'
        )
      end

      before do
        allow(gateway).to receive(:update_payment_intent).and_call_original
        allow(gateway).to receive(:fetch_or_create_customer).and_return(nil)
        allow(Stripe::PaymentIntent).to receive(:update).and_raise(refusal)
      end

      it 'closes the session and reports it as closed instead of raising' do
        allow(gateway).to receive(:retrieve_payment_intent).
          and_return(Stripe::StripeObject.construct_from(id: 'pi_existing_123', status: 'canceled'))

        result = gateway.update_payment_session(payment_session: payment_session, amount: BigDecimal('30'))

        expect(result.errors.of_kind?(:base, :closed)).to be(true)
        expect(payment_session.reload.status).to eq('canceled')
        expect(payment_session.amount).to eq(20.0)
      end

      # The keys may now reach another account or mode, where the intent
      # is still payable.
      it 'raises and leaves the session open when the keys cannot find the intent' do
        allow(gateway).to receive(:retrieve_payment_intent).
          and_raise(Stripe::InvalidRequestError.new('No such payment_intent', 'intent', code: 'resource_missing'))

        expect { gateway.update_payment_session(payment_session: payment_session, amount: BigDecimal('30')) }.
          to raise_error(Spree::Core::GatewayError, /status of canceled/)
        expect(payment_session.reload.status).to eq('pending')
      end

      it 'raises the refusal and leaves the session open when the intent can still be paid' do
        allow(gateway).to receive(:retrieve_payment_intent).
          and_return(Stripe::StripeObject.construct_from(id: 'pi_existing_123', status: 'succeeded'))

        expect { gateway.update_payment_session(payment_session: payment_session, amount: BigDecimal('30')) }.
          to raise_error(Spree::Core::GatewayError, /status of canceled/)
        expect(payment_session.reload.status).to eq('pending')
      end

      it 'raises the refusal when Stripe cannot be asked about the intent' do
        allow(gateway).to receive(:retrieve_payment_intent).and_raise(Stripe::APIConnectionError, 'timeout')

        expect { gateway.update_payment_session(payment_session: payment_session, amount: BigDecimal('30')) }.
          to raise_error(Spree::Core::GatewayError, /status of canceled/)
        expect(payment_session.reload.status).to eq('pending')
      end
    end

    context 'when Stripe cannot be reached for the update' do
      before do
        allow(gateway).to receive(:update_payment_intent).and_call_original
        allow(gateway).to receive(:fetch_or_create_customer).and_return(nil)
        allow(Stripe::PaymentIntent).to receive(:update).and_raise(Stripe::APIConnectionError, 'timeout')
      end

      it 'raises without asking Stripe about the intent again' do
        expect(gateway).not_to receive(:retrieve_payment_intent)

        expect { gateway.update_payment_session(payment_session: payment_session, amount: BigDecimal('30')) }.
          to raise_error(Spree::Core::GatewayError, /timeout/)
        expect(payment_session.reload.status).to eq('pending')
      end
    end

    it 'merges new external_data' do
      gateway.update_payment_session(
        payment_session: payment_session,
        external_data: { stripe_payment_method_id: 'pm_new' }
      )
      expect(payment_session.reload.external_data['stripe_payment_method_id']).to eq('pm_new')
      expect(payment_session.external_data['client_secret']).to eq('pi_secret_old')
    end
  end

  def intent_money
    { amount: SpreeStripe::Units.to_stripe(payment_session.amount, payment_session.currency), currency: payment_session.currency.downcase }
  end

  describe '#complete_payment_session' do
    let(:payment_session) do
      session_for(order, external_id: 'pi_complete_123')
    end

    # Wallet charges carry a full billing address; the fields the storefront
    # never collected are what patch_wallet_address fills in.
    def build_charge(billing_overrides = {}, address_overrides = {})
      default_address = {
        line1: '100 California Street', line2: nil, city: 'San Francisco',
        state: 'CA', postal_code: '94111', country: 'US'
      }
      default_billing = { name: 'John Doe', email: 'john@example.com', phone: nil }

      Stripe::StripeObject.construct_from(
        id: 'ch_test_123',
        payment_method: 'pm_test_123',
        billing_details: default_billing.merge(billing_overrides).merge(
          address: default_address.merge(address_overrides)
        ),
        payment_method_details: { type: 'card', card: { brand: 'visa', last4: '4242', exp_month: 12, exp_year: 2025 } }
      )
    end

    let(:stripe_charge) { build_charge }

    context 'when the payment intent is accepted and succeeded' do
      let(:stripe_pi) { Stripe::StripeObject.construct_from(**intent_money, id: 'pi_complete_123', status: 'succeeded', latest_charge: 'ch_test_123', payment_method: { type: 'card' }) }
      let(:payment) do
        create_payment(
          response_code: 'BGS-1',
          order: order,
          payment_method: gateway,
          amount: order.total,
          status: 'checkout'
        )
      end

      before do
        allow(gateway).to receive(:retrieve_payment_intent).and_return(stripe_pi)
        allow(gateway).to receive(:retrieve_charge).and_return(stripe_charge)
        allow(payment_session).to receive(:find_or_create_payment!).and_return(payment)
      end

      it 'completes the session' do
        gateway.complete_payment_session(payment_session: payment_session)
        expect(payment_session.reload.status).to eq('completed')
      end

      it 'completes a session an earlier decline failed, keeping the declined attempt' do
        payment_session.fail(failure_kind: :declined)

        gateway.complete_payment_session(payment_session: payment_session)

        expect(payment_session.reload.status).to eq('completed')
        expect(order.payments.failed.count).to eq(1)
      end

      it 'completes the payment with a capture event' do
        gateway.complete_payment_session(payment_session: payment_session)

        expect(payment.reload).to be_completed
        expect(payment.capture_events.sum(:amount)).to eq(payment.amount)
      end

      describe 'wallet billing address patching' do
        context 'when the charge billing address has a known country ISO' do
          let!(:california) do
            usa = Spree::Country.by_iso('US')
            usa.states.find { |state| state.abbr == 'CA' }
          end

          it 'builds the bill_address from the charge billing details' do
            order.update!(bill_address: nil)

            gateway.complete_payment_session(payment_session: payment_session)

            order.reload
            expect(order.bill_address).to be_present
            expect(order.bill_address.country.iso).to eq('US')
            expect(order.bill_address.address1).to eq('100 California Street')
            expect(order.bill_address.city).to eq('San Francisco')
            expect(order.bill_address.postal_code).to eq('94111')
            expect(order.bill_address.state).to eq(california)
            expect(order.bill_address).to be_quick_checkout
          end

          context 'for a guest order' do
            let(:order) { spree_orders(:other_draft).tap { |order| order.update!(customer: nil) } }

            it 'takes the name from the charge billing details' do
              order.update!(bill_address: nil)

              gateway.complete_payment_session(payment_session: payment_session)

              order.reload
              expect(order.bill_address.first_name).to eq('John')
              expect(order.bill_address.last_name).to eq('Doe')
            end
          end
        end

        context 'when the charge billing address country is nil' do
          let(:stripe_charge) { build_charge({}, country: nil) }

          context 'and the store has a default_market with a default_country' do
            # Great Britain: the charge's address stays valid there (no
            # subdivision required), so the fallback country actually survives
            # the address validation instead of degrading to the ship address.
            let(:default_country) { Spree::Country.by_iso('GB') }

            # The store's real default market, repointed. Stubbing cannot work
            # here: the flow reloads the order, so it sees the database rather
            # than any in-memory double.
            before do
              order.store.default_market.update!(countries: [default_country])
            end

            it 'falls back to the store default_market default_country' do
              order.update!(bill_address: nil)

              gateway.complete_payment_session(payment_session: payment_session)

              order.reload
              expect(order.bill_address).to be_present
              expect(order.bill_address.country_code).to eq(default_country.iso)
            end
          end

          context 'and the store has no default_market' do
            before do
              allow_any_instance_of(Spree::Store).to receive(:default_market).and_return(nil)
            end

            it 'falls back to the US country as last resort' do
              order.update!(bill_address: nil)

              gateway.complete_payment_session(payment_session: payment_session)

              order.reload
              expect(order.bill_address).to be_present
              expect(order.bill_address.country.iso).to eq('US')
            end
          end
        end

        context 'when the charge billing address country is an unknown ISO' do
          let(:stripe_charge) { build_charge({}, country: 'ZZ') }

          it 'ignores the unknown ISO and falls back through the chain' do
            order.update!(bill_address: nil)

            gateway.complete_payment_session(payment_session: payment_session)

            order.reload
            expect(order.bill_address).to be_present
            expect(order.bill_address.country.iso).to eq('US')
          end
        end

        context 'when the order already has a valid bill_address' do
          it 'does not modify the bill_address' do
            original_address = order.bill_address
            expect(original_address).to be_present
            expect(original_address).to be_valid

            gateway.complete_payment_session(payment_session: payment_session)

            expect(order.reload.bill_address_id).to eq(original_address.id)
          end
        end

        context 'when billing_details email fills a missing order email' do
          it 'sets the order email from billing_details' do
            order.update_column(:email, nil)

            gateway.complete_payment_session(payment_session: payment_session)

            expect(order.reload.email).to eq('john@example.com')
          end
        end

        context 'when the latest_charge is missing (no charge to patch from)' do
          let(:stripe_pi) do
            Stripe::StripeObject.construct_from(
              **intent_money,
              id: 'pi_complete_123',
              status: 'succeeded',
              latest_charge: nil,
              payment_method: { type: 'card' }
            )
          end

          it 'does not raise and still completes the session' do
            order.update!(bill_address: nil)

            expect {
              gateway.complete_payment_session(payment_session: payment_session)
            }.not_to raise_error

            expect(payment_session.reload.status).to eq('completed')
          end
        end
      end
    end

    describe 'accepting a bank-transfer intent' do
      def bank_intent(next_action)
        Stripe::StripeObject.construct_from(
          id: 'pi_bank_123',
          status: 'requires_action',
          payment_method: { type: 'us_bank_account' },
          next_action: next_action
        )
      end

      it 'accepts one that is only awaiting funds' do
        expect(gateway.payment_intent_accepted?(bank_intent(type: 'display_bank_transfer_instructions'))).to be(true)
      end

      # Funds are not on their way until the customer confirms the amounts.
      it 'refuses one still awaiting microdeposit verification' do
        expect(gateway.payment_intent_accepted?(bank_intent(type: 'verify_with_microdeposits'))).to be(false)
      end
    end

    context 'when the payment intent is accepted but not succeeded (requires_action with charge_not_required)' do
      let(:stripe_pi) do
        Stripe::StripeObject.construct_from(
          **intent_money,
          id: 'pi_complete_123',
          status: 'requires_action',
          latest_charge: 'ch_test_123',
          payment_method: { type: 'card' },
          next_action: { type: 'setup_future_usage' }
        )
      end
      let(:payment) do
        create_payment(
          response_code: 'BGS-2',
          order: order,
          payment_method: gateway,
          amount: order.total,
          status: 'checkout'
        )
      end

      before do
        allow(gateway).to receive(:retrieve_payment_intent).and_return(stripe_pi)
        allow(gateway).to receive(:retrieve_charge).and_return(stripe_charge)
        allow(gateway).to receive(:payment_intent_accepted?).and_return(true)
        allow(payment_session).to receive(:find_or_create_payment!).and_return(payment)
      end

      it 'pends the payment instead of capturing it' do
        gateway.complete_payment_session(payment_session: payment_session)

        expect(payment.reload).to be_pending
        expect(payment.capture_events).to be_empty
      end
    end

    context 'when the payment intent is not accepted' do
      let(:stripe_pi) { Stripe::StripeObject.construct_from(**intent_money, id: 'pi_complete_123', status: 'requires_payment_method', payment_method: { type: 'card' }) }

      before do
        allow(gateway).to receive(:retrieve_payment_intent).and_return(stripe_pi)
      end

      it 'fails the session' do
        gateway.complete_payment_session(payment_session: payment_session)
        expect(payment_session.reload.status).to eq('failed')
      end

      it 'does not create a payment' do
        expect(payment_session).not_to receive(:find_or_create_payment!)
        gateway.complete_payment_session(payment_session: payment_session)
      end

      it 'records a decline with no reason as declined' do
        gateway.complete_payment_session(payment_session: payment_session)

        expect(order.payments.failed.sole.failure_kind).to eq('declined')
      end

      context 'when the card was refused as expired' do
        let(:stripe_pi) do
          Stripe::StripeObject.construct_from(
            id: 'pi_complete_123', status: 'requires_payment_method', payment_method: { type: 'card' },
            last_payment_error: { type: 'card_error', code: 'expired_card', message: 'Your card has expired.', charge: 'ch_expired_1' }
          )
        end

        it "records the card as expired, with Stripe's message" do
          gateway.complete_payment_session(payment_session: payment_session)

          failed = order.payments.failed.sole
          expect(failed.failure_kind).to eq('expired_card')
          expect(failed.metadata['gateway_processing_errors']).to eq([{ 'message' => 'Your card has expired.', 'code' => 'expired_card' }])
          expect(failed.gateway_dashboard_payment_url).to end_with('/payments/ch_expired_1')
        end
      end

      context 'when the buyer never finished authenticating' do
        let(:stripe_pi) { Stripe::StripeObject.construct_from(id: 'pi_complete_123', status: 'requires_action', payment_method: { type: 'card' }) }

        it 'records the decline as needing customer authentication' do
          gateway.complete_payment_session(payment_session: payment_session)

          expect(order.payments.failed.sole.failure_kind).to eq('action_required')
        end
      end
    end

    context 'when the payment intent is in requires_capture (manual capture)' do
      let(:stripe_pi) do
        Stripe::StripeObject.construct_from(
          **intent_money,
          id: 'pi_complete_123',
          status: 'requires_capture',
          capture_method: 'manual',
          latest_charge: nil,
          payment_method: { type: 'card' }
        )
      end
      let(:payment) do
        create_payment(
          response_code: 'BGS-3',
          order: order,
          payment_method: gateway,
          amount: order.total,
          status: 'checkout'
        )
      end

      before do
        allow(gateway).to receive(:retrieve_payment_intent).and_return(stripe_pi)
        allow(payment_session).to receive(:find_or_create_payment!).and_return(payment)
      end

      it 'completes the session with the payment pending, not captured' do
        gateway.complete_payment_session(payment_session: payment_session)

        expect(payment_session.reload.status).to eq('completed')
        expect(payment.reload).to be_pending
        expect(payment.capture_events).to be_empty
      end
    end

    context 'when the intent is not for the session amount' do
      let(:stripe_pi) do
        Stripe::StripeObject.construct_from(
          id: 'pi_complete_123', status: 'succeeded', latest_charge: 'ch_test_123', payment_method: { type: 'card' },
          amount: intent_money[:amount] + 500, currency: intent_money[:currency]
        )
      end

      before do
        allow(gateway).to receive(:retrieve_payment_intent).and_return(stripe_pi)
        allow(gateway).to receive(:retrieve_charge).and_return(nil)
        allow(Rails.error).to receive(:report)
      end

      # Stripe took the money, so it is recorded at what Stripe took and returned.
      it 'records what Stripe took as a payment Spree does not keep, and reports it' do
        gateway.complete_payment_session(payment_session: payment_session)

        payment = payment_session.reload.own_payment
        expect(payment).to be_unapplied
        expect(payment.amount).to eq(payment_session.amount + 5)
        expect(payment.metadata).to include(Spree::Payment::PROVIDER_REFERENCE => 'ch_test_123')
        expect(Rails.error).to have_received(:report).
          with(an_instance_of(Spree::PaymentSession::SettlementMismatch), hash_including(source: 'spree.payment_sessions.settle'))
      end
    end

    # Regression: settlement used to route through the gateway's authorize and
    # purchase verbs, which look the owner up in store.orders — a lookup that
    # can never find a cart, so every checkout-time (cart-owned) settlement
    # failed with 'Order not found'.
    context 'when the session is owned by a cart' do
      let(:cart) { spree_carts(:filled).tap { |cart| cart.update!(customer: customer) } }
      let(:payment_session) do
        session_for(cart)
      end
      let(:stripe_pi) do
        Stripe::StripeObject.construct_from(
          **intent_money,
          id: payment_session.external_id,
          status: 'succeeded',
          latest_charge: 'ch_cart_123',
          payment_method: { type: 'card' }
        )
      end
      let(:cart_charge) do
        Stripe::StripeObject.construct_from(
          id: 'ch_cart_123',
          payment_method: 'pm_cart_123',
          billing_details: {
            name: 'John Doe', email: 'john@example.com', phone: nil,
            address: { line1: '100 California Street', line2: nil, city: 'San Francisco',
                       state: 'CA', postal_code: '94111', country: 'US' }
          },
          payment_method_details: {
            type: 'card',
            card: { brand: 'visa', last4: '4242', exp_month: 12, exp_year: 2035, fingerprint: 'fp_cart',
                    checks: nil, wallet: nil }
          }
        )
      end

      before do
        allow(gateway).to receive(:retrieve_payment_intent).and_return(stripe_pi)
        allow(gateway).to receive(:retrieve_charge).and_return(cart_charge)
        allow(gateway).to receive(:fetch_or_create_customer).and_return(nil)
      end

      it 'settles the payment on the cart' do
        gateway.complete_payment_session(payment_session: payment_session)

        expect(payment_session.reload.status).to eq('completed')
        payment = cart.payments.last
        expect(payment).to be_completed
        expect(payment.response_code).to eq(payment_session.external_id)
      end
    end

    context 'when the session is already completed' do
      let(:stripe_pi) { Stripe::StripeObject.construct_from(**intent_money, id: 'pi_complete_123', status: 'requires_payment_method', payment_method: { type: 'card' }) }

      before do
        payment_session.update_column(:status, 'completed')
        allow(gateway).to receive(:retrieve_payment_intent).and_return(stripe_pi)
      end

      it 'does not fail a completed session' do
        gateway.complete_payment_session(payment_session: payment_session)
        expect(payment_session.reload.status).to eq('completed')
      end
    end
  end

  describe '#parse_webhook_event' do
    let(:raw_body) { '{"id": "evt_test"}' }
    let(:headers) { { 'HTTP_STRIPE_SIGNATURE' => 'sig_test' } }

    context 'with payment_intent.succeeded event' do
      let(:stripe_event) do
        Stripe::StripeObject.construct_from(
          type: 'payment_intent.succeeded',
          data: { object: { **intent_money, id: 'pi_webhook_123' } }
        )
      end
      let!(:payment_session) do
        session_for(order, external_id: 'pi_webhook_123')
      end

      before do
        allow(gateway).to receive(:verify_webhook_signature).and_return(stripe_event)
      end

      it 'returns captured action with payment session' do
        result = gateway.parse_webhook_event(raw_body, headers)

        expect(result[:action]).to eq(:captured)
        expect(result[:payment_session]).to eq(payment_session)
      end

      context 'when the intent is in another currency than the session' do
        let(:stripe_event) do
          Stripe::StripeObject.construct_from(
            type: 'payment_intent.succeeded',
            data: { object: { **intent_money, currency: 'eur', id: 'pi_webhook_123' } }
          )
        end

        # Core checks it against the session, so it can tell the currency apart.
        it 'reports the currency Stripe took' do
          result = gateway.parse_webhook_event(raw_body, headers)

          expect(result[:metadata]).to include('currency' => 'EUR')
        end
      end

      context 'when the intent is not for the session amount' do
        let(:stripe_event) do
          Stripe::StripeObject.construct_from(
            type: 'payment_intent.succeeded',
            data: { object: { **intent_money, amount: intent_money[:amount] - 1, id: 'pi_webhook_123' } }
          )
        end

        it 'reports the amount Stripe took, in major units' do
          result = gateway.parse_webhook_event(raw_body, headers)

          taken = SpreeStripe::Units.from_stripe(intent_money[:amount] - 1, intent_money[:currency])
          expect(result[:metadata]).to include('amount' => taken.to_s('F'), 'currency' => intent_money[:currency].upcase)
        end
      end
    end

    context 'with payment_intent.payment_failed event' do
      let(:stripe_event) do
        Stripe::StripeObject.construct_from(
          type: 'payment_intent.payment_failed',
          data: { object: { id: 'pi_failed_123', status: 'requires_payment_method', latest_charge: 'ch_failed_123',
                            last_payment_error: { type: 'card_error', code: 'card_declined', decline_code: 'insufficient_funds',
                                                  message: 'Your card has insufficient funds.', charge: 'ch_failed_123' } } }
        )
      end
      let!(:payment_session) do
        session_for(order, external_id: 'pi_failed_123')
      end

      before do
        allow(gateway).to receive(:verify_webhook_signature).and_return(stripe_event)
      end

      it 'returns failed action' do
        result = gateway.parse_webhook_event(raw_body, headers)

        expect(result[:action]).to eq(:failed)
        expect(result[:payment_session]).to eq(payment_session)
        expect(result[:metadata]).to include('reference' => 'ch_failed_123')
      end

      it "names the failure kind and Stripe's message for the refused attempt" do
        metadata = gateway.parse_webhook_event(raw_body, headers)[:metadata]

        expect(metadata).to eq('failure_kind' => 'insufficient_funds', 'reason' => 'Your card has insufficient funds.',
                               'reason_code' => 'insufficient_funds', 'reference' => 'ch_failed_123')
      end

      context 'when the buyer failed the authentication the bank asked for' do
        let(:stripe_event) do
          Stripe::StripeObject.construct_from(
            type: 'payment_intent.payment_failed',
            data: { object: { id: 'pi_failed_123', status: 'requires_payment_method',
                              last_payment_error: { type: 'invalid_request_error', code: 'payment_intent_authentication_failure' } } }
          )
        end

        it 'names the failure as failed authentication' do
          expect(gateway.parse_webhook_event(raw_body, headers)[:metadata]).
            to eq('failure_kind' => 'authentication_failed', 'reason_code' => 'payment_intent_authentication_failure')
        end
      end

      context 'when the card was reported stolen' do
        let(:stripe_event) do
          Stripe::StripeObject.construct_from(
            type: 'payment_intent.payment_failed',
            data: { object: { id: 'pi_failed_123', status: 'requires_payment_method',
                              last_payment_error: { type: 'card_error', code: 'card_declined', decline_code: 'stolen_card' } } }
          )
        end

        it 'names the card as lost or stolen' do
          expect(gateway.parse_webhook_event(raw_body, headers)[:metadata]).
            to eq('failure_kind' => 'lost_or_stolen', 'reason_code' => 'stolen_card')
        end
      end

      context 'when Stripe names no refused charge, such as a bank debit that failed' do
        let(:stripe_event) do
          Stripe::StripeObject.construct_from(
            type: 'payment_intent.payment_failed',
            data: { object: { id: 'pi_failed_123', status: 'requires_payment_method', latest_charge: 'py_debit_123',
                              last_payment_error: { type: 'invalid_request_error', code: 'debit_not_authorized' } } }
          )
        end

        it "names the intent's latest charge" do
          expect(gateway.parse_webhook_event(raw_body, headers)[:metadata]).to include('reference' => 'py_debit_123')
        end
      end
    end

    context 'with unsupported event type' do
      let(:stripe_event) do
        Stripe::StripeObject.construct_from(
          type: 'customer.created',
          data: { object: { id: 'cus_123' } }
        )
      end

      before do
        allow(gateway).to receive(:verify_webhook_signature).and_return(stripe_event)
      end

      it 'returns nil' do
        expect(gateway.parse_webhook_event(raw_body, headers)).to be_nil
      end
    end

    context 'when payment session is not found' do
      let(:stripe_event) do
        Stripe::StripeObject.construct_from(
          type: 'payment_intent.succeeded',
          data: { object: { id: 'pi_unknown_123' } }
        )
      end

      before do
        allow(gateway).to receive(:verify_webhook_signature).and_return(stripe_event)
      end

      it 'returns nil' do
        expect(gateway.parse_webhook_event(raw_body, headers)).to be_nil
      end
    end
  end
end
