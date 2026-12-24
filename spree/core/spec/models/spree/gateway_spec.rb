require 'spec_helper'

describe Spree::Gateway, type: :model do
  use_record_fixtures

  class Provider
    def initialize(options); end

    def imaginary_method; end
  end

  class TestGateway < Spree::Gateway
    preference :publishable_preference1, :string
    preference :publishable_preference2, :string
    preference :private_preference, :string
    preference :threshold_amount, :decimal, default: 9.99

    def provider_class
      Provider
    end

    private

    def public_preference_keys
      [:publishable_preference1, :publishable_preference2]
    end
  end

  it 'hands the provider typed preference values' do
    expect(TestGateway.new.options[:threshold_amount]).to eq(BigDecimal('9.99'))
  end

  it 'passes through all arguments on a method_missing call' do
    gateway = TestGateway.new
    expect(gateway.provider).to receive(:imaginary_method).with('foo')
    gateway.imaginary_method('foo')
  end

  context 'Validations' do
    before do
      allow(Spree::PaymentMethod).to receive(:providers).and_return([TestGateway, Spree::Gateway::Bogus])
    end

    it 'validates the type' do
      expect(TestGateway.new(store: @default_store).valid?).to be_truthy
    end

    it 'automatically sets the name' do
      expect(TestGateway.new.name).to eq('Test')
    end
  end

  context 'fetching payment sources' do
    let(:store) { @default_store }
    let(:order) { store.orders.create(customer_id: 1, total: 100) }

    let(:has_card) { Spree::Gateway::Bogus.create!(name: 'Credit Card 1') }
    let(:no_card) { Spree::Gateway::Bogus.create!(name: 'Credit Card 2') }

    let(:cc) do
      Spree::CreditCard.create!(
        name: 'Spree Commerce',
        number: '4111111111111111',
        month: 12,
        year: 1.year.from_now.year,
        verification_value: 123,
        cc_type: 'visa',
        payment_method: has_card,
        gateway_customer_profile_id: 'EFWE'
      )
    end

    let(:payment) do
      Spree::Payment.create!(amount: 45.75, response_code: 'BGS-1', order: order, source: cc, payment_method: has_card)
    end

    it 'finds credit cards associated with a completed order' do
      allow(payment.order).to receive_messages completed?: true

      expect(no_card.reusable_sources(payment.order)).to be_empty
      expect(has_card.reusable_sources(payment.order)).not_to be_empty
    end

    it 'finds credit cards associated with the order user' do
      cc.update_column :user_id, 1
      allow(payment.order).to receive_messages completed?: false

      expect(no_card.reusable_sources(payment.order)).to be_empty
      expect(has_card.reusable_sources(payment.order)).not_to be_empty
    end
  end

  it 'returns exchange multiplier for gateway' do
    gateway = TestGateway.new

    rate = Spree::Gateway::FROM_DOLLAR_TO_CENT_RATE
    expect(gateway.exchange_multiplier).to eq rate
  end

  it 'returns public preferences' do
    gateway = TestGateway.new
    gateway.preferences[:publishable_preference1] = 'public1'
    gateway.preferences[:publishable_preference2] = 'public2'
    gateway.preferences[:private_preference] = 'secret'

    expect(gateway.public_preferences).to eq({
      publishable_preference1: 'public1',
      publishable_preference2: 'public2'
    })
  end

  describe '.api_type' do
    # Provider gems each ship a top-level `Gateway` class, so the default
    # `Spree::Base.api_type` (demodulize + underscore) collapses every
    # provider to `"gateway"`. The override must fall back to the outer
    # module to keep shorthands unique on the wire.
    before do
      stub_const('SpreeStripe', Module.new)
      stub_const('SpreeStripe::Gateway', Class.new(Spree::Gateway))
      stub_const('SpreeAdyen', Module.new)
      stub_const('SpreeAdyen::Gateway', Class.new(Spree::Gateway))
      stub_const('SpreePaypalCheckout', Module.new)
      stub_const('SpreePaypalCheckout::Gateway', Class.new(Spree::Gateway))
      stub_const('AcmePayments', Module.new)
      stub_const('AcmePayments::Gateway', Class.new(Spree::Gateway))
    end

    it 'uses the outer module name for Spree-prefixed gateway gems' do
      expect(SpreeStripe::Gateway.api_type).to eq('stripe')
      expect(SpreeAdyen::Gateway.api_type).to eq('adyen')
      expect(SpreePaypalCheckout::Gateway.api_type).to eq('paypal_checkout')
    end

    it 'underscores a non-Spree outer module name' do
      expect(AcmePayments::Gateway.api_type).to eq('acme_payments')
    end

    it 'falls back to "gateway" for the bare Spree::Gateway parent' do
      expect(Spree::Gateway.api_type).to eq('gateway')
    end

    it 'leaves subclasses nested under a Gateway module untouched' do
      # `Spree::Gateway::Bogus.demodulize` → `"Bogus"`, so the
      # `super == "gateway"` short-circuit doesn't fire.
      expect(Spree::Gateway::Bogus.api_type).to eq('bogus')
      expect(Spree::Gateway::CustomPaymentSourceMethod.api_type).to eq('custom_payment_source_method')
    end

    it 'produces unique values for every registered payment provider' do
      allow(Spree::PaymentMethod).to receive(:providers).and_return(
        Spree::PaymentMethod.providers + [SpreeStripe::Gateway, SpreeAdyen::Gateway, SpreePaypalCheckout::Gateway]
      )
      types = Spree::PaymentMethod.providers.map(&:api_type)

      expect(types).to eq(types.uniq), "Duplicate api_type values: #{types.tally.select { |_, n| n > 1 }.keys.inspect}"
    end
  end

  describe '#gateway_dashboard_payment_url' do
    it 'returns nil' do
      expect(TestGateway.new.gateway_dashboard_payment_url(Spree::Payment.new(
                                                             order: spree_orders(:placed),
                                                             payment_method: spree_payment_methods(:credit_card),
                                                             source: spree_credit_cards(:ready_to_ship),
                                                             amount: 45.75,
                                                             response_code: 'BGS-2',
                                                             transaction_id: '123'
                                                           ))).to be_nil
    end
  end
end
