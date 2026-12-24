require 'spec_helper'

RSpec.describe Spree::Integration, type: :model do
  use_record_fixtures

  subject(:integration) { Spree::Integration.new(type: 'Spree::Integration', active: true) }

  it { is_expected.to be_valid }

  describe 'type registration' do
    let(:registered_class) do
      Class.new(described_class) do
        def self.name = 'TestIntegrations::Registered'
      end
    end

    before { stub_const('TestIntegrations::Registered', registered_class) }

    it 'accepts any type while no integrations are registered' do
      expect(Spree::Integration.new(active: true, type: 'Spree::Integration')).to be_valid
    end

    it 'rejects unregistered types once the registry is populated' do
      Spree.integrations << 'TestIntegrations::Registered'

      expect(Spree::Integration.new(active: true, type: 'TestIntegrations::Registered')).to be_valid
      expect(Spree::Integration.new(active: true, type: 'Spree::Integration')).not_to be_valid
    ensure
      Spree.integrations.delete('TestIntegrations::Registered')
    end

    it 'keeps existing rows loadable after their gem is uninstalled' do
      integration = Spree::Integration.create!(type: 'Spree::Integration', active: true)

      Spree.integrations << 'TestIntegrations::Registered'

      expect(integration.reload).to be_valid
    ensure
      Spree.integrations.delete('TestIntegrations::Registered')
    end
  end

  describe '#replaced_customer_emails' do
    it 'takes over no customer email by default' do
      expect(integration.replaced_customer_emails).to eq([])
    end
  end

  describe 'gallery metadata' do
    let(:described_klass) do
      Class.new(described_class) do
        def self.name = 'SpreeCarrier::Integration'
        def self.description = 'Fallback description'
      end
    end

    before { stub_const('SpreeCarrier::Integration', described_klass) }

    it 'declares no logo, setup guide or description by default' do
      expect(described_class.logo_url).to be_nil
      expect(described_class.docs_url).to be_nil
      expect(described_class.description).to be_nil
    end

    it 'falls back to the class description without a translation' do
      expect(SpreeCarrier::Integration.human_description).to eq('Fallback description')
    end

    it 'prefers the Rails translation for the current locale' do
      translations = { spree: { integrations: { carrier: { description: 'Translated' } } } }
      I18n.backend.store_translations(:en, translations)

      expect(SpreeCarrier::Integration.human_description).to eq('Translated')
    ensure
      I18n.backend.reload!
    end
  end

  describe 'verify before activate' do
    let(:failing_class) do
      Class.new(described_class) do
        def self.name = 'TestIntegrations::Failing'

        def can_connect?
          self.connection_error_message = 'bad credentials'
          false
        end
      end
    end

    before { stub_const('TestIntegrations::Failing', failing_class) }

    it 'saves failing credentials fine while inactive' do
      expect(TestIntegrations::Failing.new(store: @default_store, active: false)).to be_valid
    end

    it 'blocks activation with the connection error message' do
      integration = TestIntegrations::Failing.new(store: @default_store, active: true)

      expect(integration).not_to be_valid
      expect(integration.errors[:base]).to include('bad credentials')
      expect(integration.errors.full_messages).to include('bad credentials')
    end

    it 'does not re-verify an already active integration on unrelated saves' do
      integration = Spree::Integration.create!(type: 'Spree::Integration', active: true)

      expect(integration).not_to receive(:can_connect?)
      integration.update!(updated_at: Time.current)
    end

    it 'declares no connection preferences by default' do
      expect(described_class.connection_preferences).to eq([])
    end

    context 'when an active integration declares its connection preferences' do
      let(:failing_class) do
        Class.new(described_class) do
          preference :api_key, :password
          preference :logging_enabled, :boolean, default: false

          def self.name = 'TestIntegrations::Failing'
          def self.connection_preferences = %i[api_key]

          def can_connect?
            preferred_api_key == 'valid-key' || begin
              self.connection_error_message = 'bad credentials'
              false
            end
          end
        end
      end

      let(:integration) do
        TestIntegrations::Failing.create!(store: @default_store, active: true, preferred_api_key: 'valid-key')
      end

      it 'refuses a changed connection preference that fails the check, keeping the stored value' do
        expect(integration.update(preferred_api_key: 'wrong-key')).to be(false)
        expect(integration.errors[:base]).to include('bad credentials')
        expect(integration.reload.preferred_api_key).to eq('valid-key')
        expect(integration).to be_active
      end

      it 'refuses a failing secret assigned as part of the whole preferences hash' do
        expect(integration.update(preferences: integration.preferences.merge(api_key: 'wrong-key'))).to be(false)
        expect(integration.reload.preferred_api_key).to eq('valid-key')
      end

      it 'saves a changed connection preference that passes the check' do
        allow(integration).to receive(:can_connect?).and_return(true)

        expect(integration.update(preferred_api_key: 'another-valid-key')).to be(true)
        expect(integration).to have_received(:can_connect?).once
      end

      it 'makes no check when only another preference changes' do
        expect(integration).not_to receive(:can_connect?)

        integration.update!(preferred_logging_enabled: true)
      end

      it 'makes no check when a connection preference is set to the value it holds' do
        expect(integration).not_to receive(:can_connect?)

        integration.update!(preferred_api_key: 'valid-key')
      end

      it 'makes no check while the integration is inactive' do
        integration.update!(active: false)

        expect(integration.update(preferred_api_key: 'wrong-key')).to be(true)
      end
    end
  end
  describe '.call_log?' do
    it 'is false unless an integration records its calls' do
      expect(described_class.call_log?).to be(false)
    end
  end

  describe '#log_call' do
    let!(:integration) { Spree::Integration.create!(type: 'Spree::Integration', active: true) }
    let(:entry) do
      { operation: :create_transaction, status: 201, duration_ms: 87,
        request: { 'code' => 'R1' }, response: { 'totalTax' => 1.5 } }
    end

    it 'writes one row at once outside a transaction' do
      integration.log_call(**entry)

      log = integration.logs.sole
      expect(log).to have_attributes(operation: 'create_transaction', status: 201, duration_ms: 87, error: nil,
                                     request: { 'code' => 'R1' }, response: { 'totalTax' => 1.5 })
    end

    it 'records a call nothing answered' do
      integration.log_call(**entry, status: nil, response: nil, error: 'Faraday::TimeoutError')

      expect(integration.logs.sole).to have_attributes(status: nil, response: nil, error: 'Faraday::TimeoutError')
    end

    it 'cuts a long error to the width of its column' do
      integration.log_call(**entry, status: nil, response: nil, error: 'x' * 400)

      expect(integration.logs.sole.error.length).to eq(255)
    end

    it 'waits for the transaction around it to commit' do
      ApplicationRecord.transaction do
        integration.log_call(**entry)

        expect(Spree::IntegrationLog.count).to eq(0)
      end

      expect(Spree::IntegrationLog.count).to eq(1)
    end

    it 'keeps the record of a call whose transaction rolls back' do
      ApplicationRecord.transaction do
        integration.log_call(**entry)
        raise ActiveRecord::Rollback
      end

      expect(integration.logs.count).to eq(1)
    end

    it 'waits for the outermost transaction when a savepoint rolls back' do
      ApplicationRecord.transaction do
        ApplicationRecord.transaction(requires_new: true) do
          integration.log_call(**entry)
          raise ActiveRecord::Rollback
        end

        expect(Spree::IntegrationLog.count).to eq(0)
      end

      expect(Spree::IntegrationLog.count).to eq(1)
    end

    it 'writes once when a nested transaction commits inside one that rolls back' do
      ApplicationRecord.transaction do
        ApplicationRecord.transaction(requires_new: true) { integration.log_call(**entry) }
        raise ActiveRecord::Rollback
      end

      expect(Spree::IntegrationLog.count).to eq(1)
    end

    it 'keeps the calls a new integration makes while it is being saved' do
      fresh = Spree::Integration.new(type: 'Spree::Integration', active: true, store: spree_stores(:other))
      fresh.define_singleton_method(:can_connect?) do
        log_call(operation: :ping, status: 200, duration_ms: 5, request: nil, response: {})
        true
      end

      fresh.save!

      expect(fresh.logs.sole.operation).to eq('ping')
    end

    it 'drops the calls of an integration that was never saved, without reporting them' do
      fresh = Spree::Integration.new(type: 'Spree::Integration', active: true, store: spree_stores(:other))
      fresh.define_singleton_method(:can_connect?) do
        log_call(operation: :ping, status: 401, duration_ms: 5, request: nil, response: {})
        self.connection_error_message = 'Invalid credentials'
        false
      end
      allow(Rails.error).to receive(:report)

      expect(fresh.save).to be(false)
      expect(Spree::IntegrationLog.count).to eq(0)
      expect(Rails.error).not_to have_received(:report)
    end

    it 'cuts a body past the limit to the start of its JSON' do
      codes = Array.new(2_000) { |index| { 'taxCode' => "PC#{index}", 'description' => 'Clothing and related products' } }

      integration.log_call(**entry, response: { 'value' => codes })

      response = integration.logs.sole.response
      expect(response).to include('truncated' => true, 'bytes' => { 'value' => codes }.to_json.bytesize)
      expect(response.to_json.bytesize).to be <= described_class::LOG_BODY_LIMIT
      expect(response['preview']).to start_with('{"value":[{"taxCode":"PC0"')
    end

    it 'keeps a body as it was when the call was logged' do
      request = { 'code' => 'R1', 'lines' => [{ 'amount' => 10 }] }

      ApplicationRecord.transaction do
        integration.log_call(**entry, request: request)
        request['code'] = 'R2'
        request['lines'].first['amount'] = 20
      end

      expect(integration.logs.sole.request).to eq('code' => 'R1', 'lines' => [{ 'amount' => 10 }])
    end

    it 'keeps a cut body within the limit once encoded' do
      quotes = '"' * (described_class::LOG_BODY_LIMIT / 2)

      integration.log_call(**entry, response: { 'value' => quotes })

      expect(integration.logs.sole.response.to_json.bytesize).to be <= described_class::LOG_BODY_LIMIT
    end

    it 'records a call with no duration as taking none' do
      integration.log_call(**entry, duration_ms: nil)

      expect(integration.logs.sole.duration_ms).to eq(0)
    end

    it 'keeps the call when a body cannot be encoded, noting the body instead' do
      integration.log_call(**entry, status: 502, response: "\xFF<html>Bad Gateway</html>".b)

      log = integration.logs.sole
      expect(log).to have_attributes(status: 502, request: { 'code' => 'R1' })
      expect(log.response).to include('unreadable' => true)
    end

    it 'reports a failed write instead of raising' do
      allow(Spree::IntegrationLog).to receive(:create!).and_raise(ActiveRecord::StatementInvalid, 'disk full')
      allow(Rails.error).to receive(:report)

      expect { integration.log_call(**entry) }.not_to raise_error
      expect(Rails.error).to have_received(:report).with(an_instance_of(ActiveRecord::StatementInvalid),
                                                         hash_including(handled: true, source: 'spree.core'))
    end

    it 'deletes its rows with the integration' do
      integration.log_call(**entry)

      expect { integration.destroy }.to change(Spree::IntegrationLog, :count).by(-1)
    end
  end
end
