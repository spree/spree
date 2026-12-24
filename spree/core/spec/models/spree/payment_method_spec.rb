require 'spec_helper'

describe Spree::PaymentMethod, type: :model do
  use_record_fixtures

  let(:new_record) { Spree::PaymentMethod::Check.new(name: 'Bank transfer', store: @default_store) }

  it_behaves_like 'metadata'

  let(:store) { @default_store }

  # Register test gateways into the global provider registry, restoring it
  # afterwards so the mutation doesn't leak into other specs sharing the
  # process (e.g. gateway_spec's "unique api_type" check).
  around do |example|
    original = Spree.payment_methods.dup
    Spree.payment_methods << TestGateway
    Spree.payment_methods << Spree::Gateway::Test
    example.run
  ensure
    Spree.payment_methods.replace(original)
  end

  describe 'validations' do
    it 'requires a name unique within the store' do
      Spree::PaymentMethod::Check.create!(name: 'Bank transfer', store: store)

      expect(Spree::PaymentMethod::Check.new(name: 'Bank transfer', store: store)).not_to be_valid
      expect(Spree::PaymentMethod::Check.new(name: 'Bank transfer', store: spree_stores(:other))).to be_valid
    end

    it 'frees the name of a soft-deleted method' do
      Spree::PaymentMethod::Check.create!(name: 'Bank transfer', store: store).destroy

      expect(Spree::PaymentMethod::Check.new(name: 'Bank transfer', store: store)).to be_valid
    end
  end

  context 'visibility scopes' do
    without_record_fixtures

    let!(:visible_method) do
      store.payment_methods.create!(
        type: 'Spree::Gateway::Test', name: 'Visible', active: true, description: 'foofah'
      )
    end

    let!(:admin_only_method) do
      store.payment_methods.create!(
        type: 'Spree::Gateway::Test', name: 'Admin only', active: true,
        storefront_visible: false, description: 'foofah'
      )
    end

    describe '.storefront_visible' do
      it 'returns only customer-facing methods' do
        expect(Spree::PaymentMethod.storefront_visible).to contain_exactly(visible_method)
      end
    end

    describe '.admin_only' do
      it 'returns only backoffice methods' do
        expect(Spree::PaymentMethod.admin_only).to contain_exactly(admin_only_method)
      end
    end

    describe '.available' do
      it 'returns every active method regardless of storefront visibility' do
        expect(Spree::PaymentMethod.available).to contain_exactly(visible_method, admin_only_method)
      end

      it 'excludes inactive methods' do
        visible_method.update!(active: false)
        expect(Spree::PaymentMethod.available).to contain_exactly(admin_only_method)
      end
    end

    describe '.for_store' do
      it 'excludes methods belonging to another store' do
        store_2 = Spree::Store.create!(
          name: 'Other Store 1',
          code: 'other-1',
          url: 'other1.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD'
        )
        method_from_other_store = store_2.payment_methods.create!(
          type: 'Spree::Gateway::Test',
          name: 'Display Both',
          active: true,
          description: 'foofah'
        )
        methods = Spree::PaymentMethod.for_store(store)
        expect(methods).not_to include(method_from_other_store)
        expect(methods).to contain_exactly(visible_method, admin_only_method)
      end
    end
  end

  describe 'legacy display_on bridge' do
    let(:visible_method) { Spree::PaymentMethod::Check.new(name: 'Check 6') }
    let(:admin_only_method) { Spree::PaymentMethod::Check.new(name: 'Check 7', storefront_visible: false) }

    before { allow(Spree::Deprecation).to receive(:warn) }

    it 'reads the boolean back as the old tri-state value' do
      expect(visible_method.display_on).to eq('both')
      expect(Spree::Deprecation).to have_received(:warn).with(/display_on is deprecated/)
      expect(admin_only_method.display_on).to eq('back_end')
    end

    it 'writes back_end as hidden and every other value as visible' do
      method = Spree::PaymentMethod::Check.new(name: 'Check 8')

      method.display_on = 'back_end'
      expect(method.storefront_visible).to be false

      method.display_on = 'front_end'
      expect(method.storefront_visible).to be true

      method.display_on = 'both'
      expect(method.storefront_visible).to be true
    end

    it 'maps available_on_front_end? onto storefront visibility' do
      expect(visible_method.available_on_front_end?).to be true
      expect(admin_only_method.available_on_front_end?).to be false
    end
  end

  describe '#unattended_payments_supported?' do
    it 'is false until a method says it can charge a saved source with no buyer present' do
      expect(Spree::PaymentMethod::Check.new.unattended_payments_supported?).to be(false)
      expect(Spree::Gateway::Bogus.new.unattended_payments_supported?).to be(true)
    end
  end

  describe 'agent payments' do
    let(:payment_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 1', store: store) }
    let(:handler) do
      Spree::AgentPayments::Handler.new(name: 'com.example.payments', id: Spree::AgentPayments::Handler.id_for('example', payment_method),
                                        version: '2026-08-25', instruments: ['card'])
    end

    def requirement(status)
      Spree::AgentPayments::Requirement.new(code: 'profile', status: status, message: 'Create a profile', url: 'https://example.com')
    end

    it 'answers a test payment the provider raised on as failed, in its own words for a refusal' do
      allow(payment_method).to receive(:test_agent_payment).and_raise(Spree::Core::GatewayError, 'Test mode is off')
      expect(payment_method.checked_test_agent_payment).to have_attributes(status: 'failed', message: 'Test mode is off')

      allow(payment_method).to receive(:test_agent_payment).and_raise(Timeout::Error)
      allow(Rails.error).to receive(:report)
      expect(payment_method.checked_test_agent_payment).
        to have_attributes(status: 'failed', message: I18n.t('spree.agent_payments.provider_unavailable'))
      expect(Rails.error).to have_received(:report).with(an_instance_of(Timeout::Error), source: 'spree.agent_payments')
    end

    it 'offers nothing and cannot run a test payment by default' do
      expect(payment_method.agent_payments_enabled).to be(false)
      expect(payment_method.agent_payment_handlers).to eq([])
      expect(payment_method.agent_payment_requirements).to eq([])
      expect(payment_method.test_agent_payment).to be_unsupported
    end

    describe '#agent_payments_supported?' do
      let(:check) { Spree::PaymentMethod::Check.create!(name: 'Check 9', store: store) }

      it 'is false until a method says agents can pay with it' do
        expect(check.agent_payments_supported?).to be(false)
        expect(payment_method.agent_payments_supported?).to be(true)
      end

      it 'refuses to turn agent payments on without asking the provider' do
        allow(check).to receive(:agent_payment_requirements)

        expect(check.update(agent_payments_enabled: true)).to be(false)
        expect(check.errors[:agent_payments_enabled].first).to include('does not take payment from AI agents')
        expect(check).not_to have_received(:agent_payment_requirements)
      end

      it 'offers nothing once a method stops supporting agent payments' do
        allow(payment_method).to receive(:agent_payment_handlers).and_return([handler])
        payment_method.update!(agent_payments_enabled: true)
        allow(payment_method).to receive(:agent_payments_supported?).and_return(false)

        expect(payment_method.offered_agent_payment_handlers).to eq([])
      end
    end

    it 'keeps the switch out of the provider settings form' do
      expect(Spree::PaymentMethod::Check.serialized_preference_schema.pluck(:key)).not_to include(:agent_payments_enabled)
      expect(payment_method.serialized_preferences).not_to have_key('agent_payments_enabled')
    end

    describe '#offered_agent_payment_handlers' do
      before { allow(payment_method).to receive(:agent_payment_handlers).and_return([handler]) }

      it 'offers nothing until the merchant turns agent payments on' do
        expect(payment_method.offered_agent_payment_handlers).to eq([])

        payment_method.update!(agent_payments_enabled: true)

        expect(payment_method.offered_agent_payment_handlers).to eq([handler])
      end

      it 'never asks for the requirements, which may call the provider' do
        payment_method.update!(agent_payments_enabled: true)
        allow(payment_method).to receive(:agent_payment_requirements)

        expect(payment_method.offered_agent_payment_handlers).to eq([handler])
        expect(payment_method).not_to have_received(:agent_payment_requirements)
      end

      it 'drops a handler missing what an agent needs' do
        payment_method.update!(agent_payments_enabled: true)
        allow(payment_method).to receive(:agent_payment_handlers).and_return([handler, Spree::AgentPayments::Handler.new(name: 'com.example.broken')])

        expect(payment_method.offered_agent_payment_handlers).to eq([handler])
      end

      it "accepts an agent instrument only for one of this method's offered handlers" do
        expect(payment_method.agent_instrument_allowed?('agent_instrument' => { 'handler_id' => handler.id })).to be(false)

        payment_method.update!(agent_payments_enabled: true)

        expect(payment_method.agent_instrument_allowed?('agent_instrument' => { 'handler_id' => handler.id })).to be(true)
        expect(payment_method.agent_instrument_allowed?(agent_instrument: { handler_id: 'example_pm_other' })).to be(false)
        expect(payment_method.agent_instrument_allowed?('agent_instrument' => 'a string')).to be(false)
        expect(payment_method.agent_instrument_allowed?('client_secret' => 'secret')).to be(true)
        expect(payment_method.agent_instrument_allowed?(nil)).to be(true)
      end

      it 'refuses an agent instrument on every session call, whoever makes it' do
        external_data = { agent_instrument: { handler_id: handler.id } }

        expect { payment_method.create_payment_session(order: nil, external_data: external_data) }.
          to raise_error(Spree::AgentPayments::InstrumentNotAccepted)
        expect { payment_method.update_payment_session(payment_session: nil, external_data: external_data) }.
          to raise_error(Spree::AgentPayments::InstrumentNotAccepted)
        expect { payment_method.complete_payment_session(payment_session: nil, params: { external_data: external_data }) }.
          to raise_error(Spree::AgentPayments::InstrumentNotAccepted)
      end

      it 'offers nothing from an inactive method' do
        payment_method.update!(agent_payments_enabled: true, active: false)

        expect(payment_method.offered_agent_payment_handlers).to eq([])
      end
    end

    describe 'turning agent payments on' do
      before { allow(payment_method).to receive(:agent_payment_requirements).and_return([requirement('unmet')]) }

      it 'is refused while a requirement is unmet, naming it' do
        expect(payment_method.update(agent_payments_enabled: true)).to be(false)
        expect(payment_method.errors[:agent_payments_enabled].first).to include('Create a profile')
      end

      it 'is not held back by optional requirements or ones the provider cannot check' do
        allow(payment_method).to receive(:agent_payment_requirements).
          and_return([requirement('met'), requirement('optional'), requirement('unknown')])

        expect(payment_method.update(agent_payments_enabled: true)).to be(true)
      end

      it 'keeps the stored switch when a stale copy saves other settings' do
        gateway = Spree::Gateway::Bogus.create!(name: 'Credit Card 2', store: store)
        stale = described_class.find(gateway.id)
        gateway.update!(agent_payments_enabled: true)

        stale.update!(preferred_dummy_key: 'STALEKEY')

        expect(gateway.reload).to have_attributes(agent_payments_enabled: true, preferred_dummy_key: 'STALEKEY')
      end

      it 'turns the switch off when a stale copy asks to, alone or with other settings' do
        gateway = Spree::Gateway::Bogus.create!(name: 'Credit Card 3', store: store)
        stale = described_class.find(gateway.id)
        other_stale = described_class.find(gateway.id)
        gateway.update!(agent_payments_enabled: true)

        stale.update!(agent_payments_enabled: false)
        expect(gateway.reload.agent_payments_enabled).to be(false)

        gateway.update!(agent_payments_enabled: true)
        other_stale.update!(agent_payments_enabled: false, preferred_dummy_key: 'STALEKEY')
        expect(gateway.reload.agent_payments_enabled).to be(false)
      end

      it "keeps another save's provider settings when a stale copy sets the switch" do
        gateway = Spree::Gateway::Bogus.create!(name: 'Credit Card 4', store: store)
        stale = described_class.find(gateway.id)
        gateway.update!(preferred_dummy_key: 'NEWKEY', agent_payments_enabled: true)

        stale.update!(agent_payments_enabled: false)

        expect(gateway.reload).to have_attributes(agent_payments_enabled: false, preferred_dummy_key: 'NEWKEY')
      end

      it 'checks the requirements on the settings another save stored meanwhile' do
        gateway = Spree::Gateway::Bogus.create!(name: 'Credit Card 5', store: store)
        stale = described_class.find(gateway.id)
        gateway.update!(preferred_dummy_key: '')
        allow(stale).to receive(:agent_payment_requirements) do
          [requirement(stale.preferred_dummy_key.present? ? 'met' : 'unmet')]
        end

        expect(stale.update(agent_payments_enabled: true)).to be(false)
      end

      it 'never reads a stored value as its own change when validated twice' do
        gateway = Spree::Gateway::Bogus.create!(name: 'Credit Card 6', store: store)
        copy = described_class.find(gateway.id)
        gateway.update!(agent_payments_enabled: true)
        copy.preferred_dummy_key = 'COPYKEY'

        expect(copy).to be_valid
        gateway.update!(agent_payments_enabled: false)
        copy.save!

        expect(gateway.reload).to have_attributes(agent_payments_enabled: false, preferred_dummy_key: 'COPYKEY')
      end

      it 'removes a key the caller drops after validating a change to it' do
        gateway = Spree::Gateway::Bogus.create!(name: 'Credit Card 7', store: store)
        gateway.preferred_dummy_key = 'NEWKEY'
        expect(gateway).to be_valid

        gateway.preferences = gateway.preferences.except('dummy_key', :dummy_key)
        gateway.save!

        expect(described_class.where(id: gateway.id).pick(:preferences).to_h.stringify_keys).not_to have_key('dummy_key')
      end

      it 'checks the requirements on the credential another save stored meanwhile' do
        gateway = Spree::Gateway::Bogus.create!(name: 'Credit Card 8', store: store)
        stale = described_class.find(gateway.id)
        gateway.update!(preferred_dummy_secret_key: '')
        allow(stale).to receive(:agent_payment_requirements) do
          [requirement(stale.preferred_dummy_secret_key.present? ? 'met' : 'unmet')]
        end

        expect(stale.update(agent_payments_enabled: true)).to be(false)
      end

      it 'keeps a newer secret over one assigned in the whole hash before validating' do
        gateway = Spree::Gateway::Bogus.create!(name: 'Credit Card 9', store: store)
        gateway.preferences = gateway.preferences.merge('dummy_secret_key' => 'sk_old')
        expect(gateway).to be_valid

        gateway.preferred_dummy_secret_key = 'sk_new'
        gateway.save!

        expect(gateway.reload.preferred_dummy_secret_key).to eq('sk_new')
        expect(gateway.preferences).not_to have_key('dummy_secret_key')
      end

      it 'never brings back a legacy plaintext secret over a newer one' do
        gateway = Spree::Gateway::Bogus.create!(name: 'Credit Card 10', store: store)
        described_class.where(id: gateway.id).update_all(preferences: gateway.preferences.merge('dummy_secret_key' => 'sk_legacy'))
        gateway = described_class.find(gateway.id)
        expect(gateway).to be_valid

        gateway.preferred_dummy_secret_key = 'sk_new'
        gateway.save!

        expect(gateway.reload.preferred_dummy_secret_key).to eq('sk_new')
        expect(described_class.where(id: gateway.id).pick(:preferences).to_h.stringify_keys).not_to have_key('dummy_secret_key')
      end

      it 'keeps a secret another save rotated when a stale copy sets the switch' do
        gateway = Spree::Gateway::Bogus.create!(name: 'Credit Card 11', store: store)
        stale = described_class.find(gateway.id)
        gateway.update!(preferred_dummy_secret_key: 'sk_rotated')

        stale.update!(agent_payments_enabled: false)

        expect(gateway.reload.preferred_dummy_secret_key).to eq('sk_rotated')
      end

      it 'never writes a legacy secret back over one another save rotated' do
        gateway = Spree::Gateway::Bogus.create!(name: 'Credit Card 12', store: store)
        described_class.where(id: gateway.id).update_all(preferences: gateway.preferences.merge('dummy_secret_key' => 'sk_legacy'))
        stale = described_class.find(gateway.id)
        described_class.find(gateway.id).update!(preferred_dummy_secret_key: 'sk_rotated')

        stale.update!(agent_payments_enabled: false)

        expect(gateway.reload.preferred_dummy_secret_key).to eq('sk_rotated')
      end

      it 'merges a stale save that changes only a secret' do
        gateway = Spree::Gateway::Bogus.create!(name: 'Credit Card 13', store: store)
        stale = described_class.find(gateway.id)
        gateway.update!(preferred_dummy_key: 'NEWKEY', agent_payments_enabled: true)

        stale.update!(preferred_dummy_secret_key: 'sk_stale')

        expect(gateway.reload).to have_attributes(preferred_dummy_key: 'NEWKEY', agent_payments_enabled: true,
                                                  preferred_dummy_secret_key: 'sk_stale')
      end

      it 'forgets a refused switch assignment on reload' do
        gateway = Spree::Gateway::Bogus.create!(name: 'Credit Card 14', store: store)
        allow(gateway).to receive(:agent_payment_requirements).and_return([requirement('unmet')])
        expect(gateway.update(agent_payments_enabled: true)).to be(false)
        gateway.reload
        described_class.find(gateway.id).update!(agent_payments_enabled: true)

        gateway.update!(preferred_dummy_key: 'OTHER')

        expect(described_class.find(gateway.id).agent_payments_enabled).to be(true)
      end

      it 'sees a value changed in place after validating' do
        gateway = Spree::Gateway::Bogus.create!(name: 'Credit Card 15', store: store)
        gateway.agent_payments_enabled = false
        expect(gateway).to be_valid

        gateway.preferred_dummy_key.replace('INPLACE')
        gateway.save!

        expect(gateway.reload.preferred_dummy_key).to eq('INPLACE')
      end

      it 'never restores a key another save removed' do
        gateway = Spree::Gateway::Bogus.create!(name: 'Credit Card 16', store: store)
        gateway.update!(preferred_dummy_key: 'CUSTOM')
        stale = described_class.find(gateway.id)
        described_class.where(id: gateway.id).update_all(preferences: gateway.preferences.except('dummy_key', :dummy_key))

        stale.update!(agent_payments_enabled: false)

        expect(described_class.where(id: gateway.id).pick(:preferences).to_h.stringify_keys).not_to have_key('dummy_key')
      end

      it 'merges again when a validated copy saves without validation' do
        gateway = Spree::Gateway::Bogus.create!(name: 'Credit Card 17', store: store)
        copy = described_class.find(gateway.id)
        copy.preferred_dummy_key = 'COPYKEY'

        expect(copy).to be_valid
        gateway.update!(agent_payments_enabled: true)
        copy.save!(validate: false)

        expect(gateway.reload).to have_attributes(agent_payments_enabled: true, preferred_dummy_key: 'COPYKEY')
      end

      it 'checks the requirements when a stale copy turns the switch on' do
        gateway = Spree::Gateway::Bogus.create!(name: 'Credit Card 18', store: store)
        gateway.update!(agent_payments_enabled: true)
        stale = described_class.find(gateway.id)
        gateway.update!(agent_payments_enabled: false)
        allow(stale).to receive(:agent_payment_requirements).and_return([requirement('unmet')])

        expect(stale.update(agent_payments_enabled: true)).to be(false)
      end

      it 'is refused for a status the provider misspelled, which reads as unmet' do
        allow(payment_method).to receive(:agent_payment_requirements).and_return([requirement('missing')])

        expect(payment_method.update(agent_payments_enabled: true)).to be(false)
        expect(requirement('missing').status).to eq('unmet')
      end

      it "names a provider's refusal in its own words" do
        allow(payment_method).to receive(:agent_payment_requirements).
          and_raise(Spree::Core::GatewayError, 'Your account cannot take agent payments')

        expect(payment_method.update(agent_payments_enabled: true)).to be(false)
        expect(payment_method.errors[:agent_payments_enabled].first).to include('Your account cannot take agent payments')
      end

      it 'is refused, not raised, when the provider cannot be reached' do
        allow(payment_method).to receive(:agent_payment_requirements).and_raise(Timeout::Error)
        allow(Rails.error).to receive(:report)

        expect(payment_method.update(agent_payments_enabled: true)).to be(false)
        expect(payment_method.errors[:agent_payments_enabled].first).to include(I18n.t('spree.agent_payments.provider_unavailable'))
        expect(Rails.error).to have_received(:report).with(an_instance_of(Timeout::Error), source: 'spree.agent_payments')
      end

      it 'does not block other changes once it is on' do
        payment_method.update_columns(preferences: payment_method.preferences.merge(agent_payments_enabled: true))

        expect(payment_method.reload.update(name: 'Renamed')).to be(true)
      end
    end
  end

  describe '#webhook_url' do
    let(:payment_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 19') }

    it 'is an absolute url when the store url is a bare host' do
      store.update!(url: 'shop.example.com')

      url = payment_method.webhook_url

      expect(URI.parse(url).scheme).to be_present
      expect(url).to end_with("/api/v3/webhooks/payments/#{payment_method.prefixed_id}")
    end
  end

  describe '#gateway_amount' do
    it 'hands a method that takes money amounts the amount with its currency' do
      method = Spree::Gateway::Bogus.new

      expect(method.gateway_amount(BigDecimal('1000'), 'JPY')).to eq(Spree::Money.new(BigDecimal('1000'), currency: 'JPY'))
    end

    it 'hands any other method hundredths, warning once that the bridge is going' do
      legacy = Class.new(Spree::PaymentMethod) { def self.name = 'LegacyGateway' }.new
      expect(Spree::Deprecation).to receive(:warn).once.with(/accepts_money_amounts/)

      expect(legacy.gateway_amount(BigDecimal('19.99'), 'USD')).to eq(1999)
      expect(legacy.gateway_amount(BigDecimal('1000'), 'JPY')).to eq(100_000)
    end

    # Zero hundredths reads as "capture everything" to many gateways.
    it 'refuses to hand an old method an amount below a hundredth' do
      legacy = Class.new(Spree::PaymentMethod) { def self.name = 'LegacyGateway' }.new
      allow(Spree::Deprecation).to receive(:warn)

      expect { legacy.gateway_amount(BigDecimal('0.004'), 'KWD') }.to raise_error(Spree::Core::GatewayError, /hundredth/)
    end
  end

  describe '#auto_capture?' do
    class TestGateway < Spree::Gateway
      def provider_class
        Provider
      end
    end

    subject { gateway.auto_capture? }

    let(:gateway) { TestGateway.new(store: store) }

    context 'when the method has no capture method of its own' do
      before { stub_store_preferences(store, capture_method: capture_method) }

      context "and the store charges on dispatch" do
        let(:capture_method) { 'on_dispatch' }

        it 'is false' do
          expect(gateway.capture_method).to be_nil
          expect(subject).to be false
        end
      end

      context "and the store charges at checkout" do
        let(:capture_method) { 'checkout' }

        it 'is true' do
          expect(gateway.capture_method).to be_nil
          expect(subject).to be true
        end
      end
    end

    context 'when the method sets its own capture method' do
      before { stub_store_preferences(store, capture_method: 'on_dispatch') }

      it 'is true when it charges at checkout' do
        gateway.capture_method = 'checkout'
        expect(subject).to be true
      end

      it 'is false when it charges manually' do
        gateway.capture_method = 'manual'
        expect(subject).to be false
      end
    end

    context 'when only the legacy auto_capture column is set' do
      before { stub_store_preferences(store, capture_method: 'on_dispatch') }

      it 'is true when the column is true' do
        gateway.auto_capture = true
        expect(subject).to be true
      end

      # False only ever meant "not at checkout", so the store still decides.
      it 'defers to the store when the column is false' do
        gateway.auto_capture = false
        expect(subject).to be false
        expect(gateway.resolved_capture_method).to eq('on_dispatch')
      end
    end
  end

  describe '#resolved_capture_method' do
    let(:gateway) { Spree::Gateway::Bogus.new(store: store) }

    before { stub_store_preferences(store, capture_method: 'on_dispatch') }

    it 'inherits the store value when the method sets nothing' do
      expect(gateway.resolved_capture_method).to eq('on_dispatch')
    end

    it 'prefers its own value over the store' do
      gateway.capture_method = 'manual'
      expect(gateway.resolved_capture_method).to eq('manual')
    end

    it 'treats a blank write as going back to inheriting' do
      gateway.capture_method = 'manual'
      gateway.capture_method = ''
      expect(gateway.capture_method).to be_nil
      expect(gateway.resolved_capture_method).to eq('on_dispatch')
    end

    it 'rejects a value outside the vocabulary' do
      gateway.capture_method = 'whenever'
      expect(gateway).not_to be_valid
      expect(gateway.errors[:capture_method]).to be_present
    end

    # It is a column like `active` and `position`, not gateway configuration —
    # in the preferences blob it would render as a credential field and could
    # not be queried.
    it 'stays out of the provider preference schema' do
      expect(gateway.serialized_preference_schema.map { |field| field[:key] }).not_to include(:capture_method)
      expect(gateway.serialized_preferences.keys).not_to include('capture_method')
    end

    it 'is queryable' do
      Spree::PaymentMethod.create!(name: 'Test 1', store: store, capture_method: 'on_dispatch')

      expect(Spree::PaymentMethod.where(capture_method: 'on_dispatch')).to be_present
    end
  end

  describe '#available_for_order?' do
    subject { payment_method.available_for_order?(order) }

    let(:payment_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 20') }
    let(:order) { spree_orders(:empty).tap { |order| order.update!(total: 100) } }

    def pay_with_store_credit(amount)
      Spree::Payment.create!(
        order: order,
        amount: amount,
        payment_method: Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit', auto_capture: true),
        source: Spree::StoreCredit.create!(customer: order.customer, amount: 150, currency: 'USD')
      )
    end

    context 'when the order is not covered by store credit' do
      it { is_expected.to be(true) }
    end

    context 'when the order is partially covered by store credit' do
      let!(:store_credit_payment) { pay_with_store_credit(50) }

      it { is_expected.to be(true) }
    end

    context 'when the order is fully covered by store credit' do
      let!(:store_credit_payment) { pay_with_store_credit(100) }

      it { is_expected.to be(false) }
    end
  end

  describe '#rules=' do
    let(:payment_method) { Spree::PaymentMethod::Check.create!(name: 'Check 10', store: store) }
    let(:channel) { Spree::Channel.create!(name: 'Channel 1', code: 'channel-1', store: store) }

    it 'saves typed rule rows with the method, and drops rows left out' do
      payment_method.update!(rules: [{ type: 'channel_rule', preferences: { channel_ids: [channel.prefixed_id] } },
                                     { type: 'order_total_rule', preferences: { min_totals: { 'USD' => '100' } } }])

      expect(payment_method.payment_method_rules.map(&:class)).to contain_exactly(
        Spree::PaymentMethodRules::ChannelRule, Spree::PaymentMethodRules::OrderTotalRule
      )

      channel_rule = payment_method.payment_method_rules.find_by!(type: 'Spree::PaymentMethodRules::ChannelRule')
      payment_method.update!(rules: [{ id: channel_rule.prefixed_id, type: 'channel_rule', preferences: { channel_ids: [] } }])
      expect(payment_method.reload.payment_method_rules).to eq([channel_rule])
    end

    it 'replaces a rule removed and added back as the same kind in one save' do
      payment_method.update!(rules: [{ type: 'channel_rule', preferences: { channel_ids: [] } }])

      payment_method.update!(rules: [{ type: 'channel_rule', preferences: { channel_ids: [channel.prefixed_id] } }])

      expect(payment_method.reload.payment_method_rules.sole.preferred_channel_ids.map(&:to_s)).to eq([channel.id.to_s])
    end

    it 'buffers rows on a new method until it is saved' do
      new_method = Spree::PaymentMethod::Check.new(name: 'Check 11', store: store, rules: [{ type: 'company_rule' }])
      new_method.save!

      expect(new_method.payment_method_rules.map(&:class)).to eq([Spree::PaymentMethodRules::CompanyRule])
    end
  end

  describe '#eligible_for_order?' do
    let(:payment_method) { Spree::PaymentMethod::Check.create!(name: 'Check 12', store: store) }
    let(:cart) { spree_carts(:filled) }

    it 'requires the gateway hook and every rule to pass' do
      expect(payment_method.eligible_for_order?(cart)).to be(true)

      rule = Spree::PaymentMethodRules::CompanyRule.create!(payment_method: payment_method)
      expect(payment_method.reload.eligible_for_order?(cart)).to be(false)

      rule.destroy!
      expect(payment_method.reload.eligible_for_order?(cart)).to be(true)

      allow(payment_method).to receive(:available_for_order?).and_return(false)
      expect(payment_method.eligible_for_order?(cart)).to be(false)
    end
  end

  describe '#available_for_store?' do
    let!(:store_1) { spree_stores(:other) }
    let!(:pm) { Spree::Gateway::Bogus.create!(name: 'Credit Card 21') }

    it 'returns true when passed a nil value' do
      eligible = pm.available_for_store?(nil)
      expect(eligible).to be true
    end

    it 'returns false if currenct store id is not included' do
      ineligible = pm.available_for_store?(store_1)
      expect(ineligible).to be false
    end

    it 'returns true if currenct store id is included' do
      eligible = pm.available_for_store?(store)
      expect(eligible).to be true
    end
  end

  context 'when payment method is destroyed' do
    let(:payment_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 22') }
    let!(:payment) do
      Spree::Payment.create!(
        order: spree_orders(:placed),
        amount: 45.75,
        response_code: 'BGS-1',
        payment_method: payment_method,
        source: credit_card
      )
    end
    let!(:credit_card) do
      Spree::CreditCard.create!(
        name: 'Spree Commerce',
        number: '4111111111111111',
        month: 12,
        year: 1.year.from_now.year,
        verification_value: 123,
        cc_type: 'visa',
        payment_method: payment_method
      )
    end
    let!(:gateway_customer) do
      Spree::GatewayCustomer.create!(
        customer: spree_customers(:jane),
        profile_id: 'cus_1',
        payment_method: payment_method
      )
    end

    it 'destroys the payment method' do
      expect { payment_method.destroy }.to change(Spree::PaymentMethod, :count).by(-1).and change(Spree::CreditCard, :count).by(-1).and change(Spree::GatewayCustomer, :count).by(-1)
      expect(payment.reload.payment_method).to be_nil
      expect(credit_card.reload.payment_method).to be_nil
      expect(credit_card.reload.deleted_at).not_to be_nil
    end
  end

  describe 'position scoping' do
    it 'numbers positions per store, not across the whole table' do
      Spree::PaymentMethod.create!(name: 'Test 2', store: @default_store)
      other_store = spree_stores(:other)

      first_in_other_store = Spree::PaymentMethod.create!(name: 'Test 3', store: other_store)

      expect(first_in_other_store.position).to eq(1)
    end
  end

  describe 'payment session instrumentation' do
    it 'instruments provider-implemented session methods as gateway.spree_payments, once per call' do
      gateway_class = Class.new(Spree::Gateway) do
        def self.name = 'Spree::Testing::SessionGateway'

        def create_payment_session(order:, amount: nil, external_data: {})
          :session
        end
      end
      stub_const('Spree::Testing::SessionGateway', gateway_class)

      notifications = []
      subscription = ActiveSupport::Notifications.subscribe('gateway.spree_payments') do |*, payload|
        notifications << payload
      end

      result = gateway_class.new.create_payment_session(order: nil)

      expect(result).to eq(:session)
      expect(notifications.sole).to include(
        action: 'create_payment_session',
        payment_method_type: 'Spree::Testing::SessionGateway'
      )
    ensure
      ActiveSupport::Notifications.unsubscribe(subscription)
    end
  end
  # A preference the system writes rather than the operator supplies — a
  # secret a provider issues, an id it gives back.
  describe 'constrained preferences' do
    let(:gateway_class) do
      Class.new(Spree::Gateway) do
        def self.name = 'TestConstrainedGateway'

        preference :mode, :string, default: 'live', choices: %w[test live]
        preference :label, :string
        preference :threshold, :decimal, default: 0
      end
    end

    # The API refuses a JSON number for a decimal, so it must not hand one out.
    it 'serves a decimal default as a decimal string' do
      field = gateway_class.serialized_preference_schema.find { |entry| entry[:key] == :threshold }

      expect(field[:default]).to eq('0')
    end

    # The set is what the server validates against, so a form that does not
    # know it can only offer a text box the operator gets wrong.
    it 'carries the set into the schema' do
      field = gateway_class.serialized_preference_schema.find { |entry| entry[:key] == :mode }

      expect(field[:choices]).to eq(%w[test live])
    end

    it 'leaves an unconstrained preference without one' do
      field = gateway_class.serialized_preference_schema.find { |entry| entry[:key] == :label }

      expect(field).not_to have_key(:choices)
    end

    it 'reports the set for a single preference' do
      gateway = gateway_class.new

      expect(gateway.preference_choices(:mode)).to eq(%w[test live])
      expect(gateway.preference_choices(:label)).to be_nil
    end
  end

  describe 'preference order' do
    let(:gateway_class) do
      Class.new(Spree::Gateway) do
        def self.name = 'TestOrderedGateway'

        preference :api_key, :password
        preference :webhook_secret, :password
        preference :contents_type, :string
      end
    end

    # Ruby's `methods` has no meaningful order, so without this the form
    # presents credentials and optional settings in an arbitrary sequence.
    it 'follows the order the preferences were declared in' do
      keys = gateway_class.serialized_preference_schema.map { |field| field[:key] }

      expect(keys.first(3)).to eq(%i[api_key webhook_secret contents_type])
    end
  end

  describe 'internal preferences' do
    let(:gateway_class) do
      Class.new(Spree::Gateway) do
        def self.name = 'TestInternalGateway'

        preference :api_key, :password
        preference :issued_secret, :password, internal: true
      end
    end

    it 'keeps them out of the schema, so no form offers them' do
      keys = gateway_class.serialized_preference_schema.map { |field| field[:key] }

      expect(keys).to include(:api_key)
      expect(keys).not_to include(:issued_secret)
    end

    it 'reports which preferences are internal' do
      gateway = gateway_class.new

      expect(gateway.preference_internal(:issued_secret)).to be(true)
      expect(gateway.preference_internal(:api_key)).to be_nil
    end
  end

  # Describing a class needs a connection, so the schema can be asked for
  # before there is one — at boot, or in a rake task on an empty database.
  # The preferences are still described, from the declarations alone, but
  # settling on that answer would leave out every default the database holds
  # for the life of the process.
  describe 'a schema asked for before the database was up' do
    let(:gateway_class) do
      Class.new(Spree::Gateway) do
        def self.name = 'RetryableSchemaGateway'

        preference :api_key, :password
      end
    end

    it 'is retried rather than settled on' do
      allow(gateway_class).to receive(:new).and_raise(ActiveRecord::ConnectionNotEstablished)
      expect(gateway_class.preference_schema.map { |field| field[:key] }).to eq([:api_key])
      expect(gateway_class.instance_variable_get(:@preference_schema)).to be_nil

      allow(gateway_class).to receive(:new).and_call_original

      expect(gateway_class.preference_schema.map { |field| field[:key] }).to eq([:api_key])
      expect(gateway_class.instance_variable_get(:@preference_schema)).to be_present
    end

    # These memoize off the schema, so caching what they derived from its
    # empty stand-in would outlive the reason for it.
    it 'does not leave the derived lists empty either' do
      allow(gateway_class).to receive(:new).and_raise(ActiveRecord::ConnectionNotEstablished)
      gateway_class.password_preference_keys
      gateway_class.serialized_preference_schema

      allow(gateway_class).to receive(:new).and_call_original

      expect(gateway_class.password_preference_keys).to contain_exactly(:api_key)
      expect(gateway_class.serialized_preference_schema.map { |field| field[:key] }).to eq([:api_key])
    end
  end

  describe 'secret preferences' do
    let(:gateway) { Spree::Gateway::Bogus.create!(name: 'Credit Card 23') }
    let(:raw_secret_column) do
      ActiveRecord::Base.connection.select_value("SELECT secret_preferences FROM spree_payment_methods WHERE id = #{gateway.id}")
    end

    it 'stores a :password preference only in the encrypted column' do
      gateway.update!(preferred_dummy_secret_key: 'sk_live_secret')

      expect(gateway.reload.preferred_dummy_secret_key).to eq('sk_live_secret')
      expect(gateway.preferences).not_to have_key('dummy_secret_key')
      expect(raw_secret_column).to be_present
      expect(raw_secret_column).not_to include('sk_live_secret')
    end

    it 'moves a secret assigned with the whole preferences hash before saving' do
      gateway.update!(preferences: gateway.preferences.merge(dummy_secret_key: 'sk_from_hash'))

      expect(gateway.reload.preferences).not_to have_key('dummy_secret_key')
      expect(gateway.preferred_dummy_secret_key).to eq('sk_from_hash')
    end

    it 'moves a secret assigned in a plain hash with string keys, as JSON or form parameters arrive' do
      gateway.update!(preferences: { 'dummy_secret_key' => 'sk_from_json' })
      gateway.update!(preferred_dummy_secret_key: 'sk_rotated')

      expect(gateway.reload.preferences).not_to have_key('dummy_secret_key')
      expect(gateway.preferred_dummy_secret_key).to eq('sk_rotated')
    end

    it 'reads a secret assigned with the whole hash before the save moves it' do
      gateway.update!(preferred_dummy_secret_key: 'sk_old')
      gateway.preferences = gateway.preferences.merge(dummy_secret_key: 'sk_new')

      expect(gateway.preferred_dummy_secret_key).to eq('sk_new')
    end

    it "reads a secret's default without copying it into storage" do
      expect(gateway.preferred_dummy_secret_key).to eq('SECRETKEY123')
      expect(gateway.secret_preferences.to_h).not_to have_key('dummy_secret_key')
    end

    it 'hands the secrets to the gateway connection' do
      gateway.update!(preferred_dummy_secret_key: 'sk_live_secret')

      expect(gateway.reload.options).to include(dummy_secret_key: 'sk_live_secret', dummy_key: 'PUBLICKEY123')
    end

    it 'reports a secret change through the preference change methods' do
      gateway.update!(preferred_dummy_secret_key: 'sk_rotated')

      expect(gateway.saved_change_to_preferred_dummy_secret_key?).to be(true)
      expect(gateway.previously_changed_preference_names).to eq([:dummy_secret_key])
    end

    it 'does not mark a gateway without stored secrets as changed when one is read' do
      gateway.update_column(:secret_preferences, nil)
      reloaded = Spree::PaymentMethod.find(gateway.id)

      reloaded.preferred_dummy_secret_key
      reloaded.options

      expect(reloaded.changed?).to be(false)
    end

    it 'treats a secret a decorator adds to the parent class later as a secret' do
      parent = Class.new(Spree::Gateway) { def self.name = 'DecoratedGateway' }
      child = Class.new(parent) { def self.name = 'DecoratedGatewayChild' }
      expect(child.secret_preference_names).not_to include(:late_api_key)

      parent.preference :late_api_key, :password

      expect(child.secret_preference_names).to include(:late_api_key)
    end

    it 'refuses a :password preference on a model that cannot encrypt it' do
      expect do
        Class.new(Spree::Calculator) do
          def self.name = 'CalculatorWithSecret'

          preference :api_key, :password
        end
      end.to raise_error(ArgumentError, /Spree::SecretPreferences/)
    end
  end
end
