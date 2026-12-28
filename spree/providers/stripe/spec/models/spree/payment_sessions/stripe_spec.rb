require 'spec_helper'

RSpec.describe Spree::PaymentSessions::Stripe, type: :model do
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
  let(:payment_session) do
    Spree::PaymentSessions::Stripe.create!(
      order: order,
      payment_method: gateway,
      amount: order.total,
      currency: 'USD',
      external_id: 'pi_test_abc123',
      external_data: {
        'client_secret' => 'pi_secret_xyz',
        'ephemeral_key_secret' => 'ek_test_key',
        'stripe_payment_method_id' => 'pm_card_visa'
      },
      customer_external_id: 'cus_test_123'
    )
  end

  describe '#owner' do
    it 'returns the order when the session belongs to an order' do
      expect(payment_session.owner).to eq(order)
      expect(payment_session.cart).to be_nil
    end

    context 'when the owner is a cart' do
      let(:cart) { spree_carts(:filled).tap { |cart| cart.update!(customer: customer) } }
      let(:payment_session) do
        Spree::PaymentSessions::Stripe.create!(
          cart: cart,
          payment_method: gateway,
          amount: cart.total,
          currency: 'USD',
          external_id: 'pi_test_abc123'
        )
      end

      it 'returns the cart' do
        expect(payment_session.owner).to eq(cart)
        expect(payment_session.order).to be_nil
      end
    end
  end

  describe '#stripe_payment_intent' do
    let(:stripe_pi) { Stripe::StripeObject.construct_from(id: 'pi_test_abc123', status: 'succeeded') }

    it 'retrieves from Stripe via payment_method' do
      expect(gateway).to receive(:retrieve_payment_intent).with('pi_test_abc123').and_return(stripe_pi)
      expect(payment_session.stripe_payment_intent).to eq(stripe_pi)
    end

    it 'caches the result' do
      expect(gateway).to receive(:retrieve_payment_intent).once.and_return(stripe_pi)
      2.times { payment_session.stripe_payment_intent }
    end
  end

  describe '#prepare_for_settlement!' do
    let(:stripe_payment_intent) do
      Stripe::StripeObject.construct_from(id: 'pi_123', status: 'succeeded', latest_charge: 'ch_123')
    end
    let(:stripe_charge) { Stripe::StripeObject.construct_from(id: 'ch_123') }

    it 'warms the intent, the charge and the gateway customer before settlement' do
      expect(gateway).to receive(:retrieve_payment_intent).once.and_return(stripe_payment_intent)
      expect(gateway).to receive(:retrieve_charge).once.and_return(stripe_charge)
      expect(gateway).to receive(:fetch_or_create_customer).once

      payment_session.prepare_for_settlement!

      # Memoized — settlement reads hit no network.
      expect(payment_session.stripe_charge).to eq(stripe_charge)
    end
  end

  describe '#stripe_charge' do
    let(:stripe_pi) { Stripe::StripeObject.construct_from(id: 'pi_test_abc123', status: 'succeeded', latest_charge: 'ch_123') }
    let(:stripe_charge) { Stripe::StripeObject.construct_from(id: 'ch_123') }

    before do
      allow(gateway).to receive(:retrieve_payment_intent).and_return(stripe_pi)
    end

    it 'retrieves charge from Stripe' do
      expect(gateway).to receive(:retrieve_charge).with('ch_123').and_return(stripe_charge)
      expect(payment_session.stripe_charge).to eq(stripe_charge)
    end

    it 'returns nil when no latest_charge' do
      allow(stripe_pi).to receive(:latest_charge).and_return(nil)
      expect(payment_session.stripe_charge).to be_nil
    end
  end

  describe '#accepted?' do
    let(:stripe_pi) { Stripe::StripeObject.construct_from(id: 'pi_test_abc123', status: 'succeeded', payment_method: { type: 'card' }) }

    it 'delegates to payment_method' do
      allow(gateway).to receive(:retrieve_payment_intent).and_return(stripe_pi)
      expect(payment_session.accepted?).to be true
    end
  end

  describe '#successful?' do
    it 'returns true when stripe status is succeeded' do
      stripe_pi = Stripe::StripeObject.construct_from(id: 'pi_test_abc123', status: 'succeeded')
      allow(gateway).to receive(:retrieve_payment_intent).and_return(stripe_pi)
      expect(payment_session.successful?).to be true
    end

    it 'returns false when stripe status is not succeeded' do
      stripe_pi = Stripe::StripeObject.construct_from(id: 'pi_test_abc123', status: 'requires_payment_method')
      allow(gateway).to receive(:retrieve_payment_intent).and_return(stripe_pi)
      expect(payment_session.successful?).to be false
    end
  end

  describe '#find_or_create_payment!' do
    before do
      allow(gateway).to receive(:create_profile)
      allow(gateway).to receive(:retrieve_payment_intent).
        and_return(Stripe::StripeObject.construct_from(id: 'pi_test_abc123', status: 'succeeded', metadata: {}))
    end

    it 'returns nil when not persisted' do
      session = described_class.new(order: order, payment_method: gateway, amount: order.total, currency: 'USD')
      expect(session.find_or_create_payment!).to be_nil
    end

    it 'returns existing payment if present' do
      payment = create_payment(
        order: order,
        payment_method: gateway,
        response_code: payment_session.external_id,
        amount: payment_session.amount
      )
      expect(payment_session.reload.find_or_create_payment!).to eq(payment)
    end

    # Core creates the payment now; this gem contributes the source and the
    # charge reference.
    it 'creates the payment keyed on the intent, with the Stripe source' do
      allow(payment_session).to receive(:stripe_charge).and_return(nil)
      allow(payment_session).to receive(:charge_not_required?).and_return(false)

      payment = payment_session.find_or_create_payment!

      expect(payment).to be_persisted
      expect(payment.response_code).to eq(payment_session.external_id)
      expect(payment.amount).to eq(payment_session.amount)
    end

    it 'records the caller metadata on the new payment' do
      allow(payment_session).to receive(:stripe_charge).and_return(nil)
      allow(payment_session).to receive(:charge_not_required?).and_return(false)

      payment = payment_session.find_or_create_payment!(charge_id: 'ch_123')

      expect(payment.metadata['charge_id']).to eq('ch_123')
    end

    # Regression: the old gem-side implementation keyed idempotency on the
    # amount too, so a session whose amount moved minted a second payment for
    # the same intent — doubling the order's money.
    it 'does not mint a second payment when the amount changes' do
      allow(payment_session).to receive(:stripe_charge).and_return(nil)
      allow(payment_session).to receive(:charge_not_required?).and_return(false)

      first = payment_session.find_or_create_payment!
      payment_session.update!(amount: payment_session.amount - 10)
      second = payment_session.reload.find_or_create_payment!

      expect(second.id).to eq(first.id)
      expect(order.payments.count).to eq(1)
    end
  end
end
