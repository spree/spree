require 'spec_helper'

RSpec.describe SpreeAvalara::Integration do
  subject(:integration) { described_class.new(credentials) }

  let(:credentials) do
    {
      store: @default_store,
      preferred_account_number: '2000000000',
      preferred_license_key: 'test_license_key',
      preferred_company_code: 'DEFAULT'
    }
  end

  # The wire shorthand has to match the provider_id stamped on this gem's tax lines.
  it 'answers the provider id as its api type' do
    expect(described_class.api_type).to eq(SpreeAvalara::PROVIDER_ID)
  end

  describe 'preferences' do
    # The legacy names, so upgraded rows keep working; the commit switch alone
    # became a choice, which the upgrade task translates.
    it 'keeps the legacy names apart from the commit switch' do
      expect(described_class.preference_schema.map { |field| field[:key] }).to contain_exactly(
        :account_number, :license_key, :endpoint, :company_code,
        :address_validation_enabled, :document_recording, :show_rate_in_label, :logging_enabled
      )
    end

    it 'starts a new connection against the sandbox' do
      fresh = described_class.new

      expect(fresh.preferred_endpoint).to eq(described_class::SANDBOX_ENDPOINT)
      expect(fresh.preferred_document_recording).to eq('commit')
      expect(fresh.preferred_address_validation_enabled).to be(false)
      expect(fresh.preferred_show_rate_in_label).to be(false)
      expect(fresh.preferred_logging_enabled).to be(false)
    end

    it 'offers the three ways of recording documents and accepts no other' do
      integration = described_class.new(credentials)

      %w[commit save none].each do |choice|
        integration.preferred_document_recording = choice
        expect(integration).to be_valid
      end

      integration.preferred_document_recording = 'archive'
      expect(integration).not_to be_valid
    end

    it 'answers whether documents are recorded and committed' do
      integration = described_class.new(credentials)

      answers = %w[commit save none].to_h do |choice|
        integration.preferred_document_recording = choice
        [choice, [integration.records_documents?, integration.commits_documents?]]
      end

      expect(answers).to eq('commit' => [true, true], 'save' => [true, false], 'none' => [false, false])
    end

    it 'gives the client a log only while logging is on' do
      integration = described_class.new(credentials)
      expect(integration.client.log).to be_nil

      integration = described_class.new(**credentials, preferred_logging_enabled: true)
      expect(integration.client.log).to respond_to(:call)
    end

    it 'records its calls' do
      expect(described_class.call_log?).to be(true)
    end

    it "writes each logged call to the integration's log" do
      integration = described_class.create!(**credentials, preferred_logging_enabled: true)
      stub_request(:get, %r{/api/v2/utilities/ping}).to_return(
        status: 200, headers: { 'Content-Type' => 'application/json' }, body: { authenticated: true }.to_json
      )

      integration.client.ping

      expect(integration.logs.sole).to have_attributes(operation: 'ping', status: 200,
                                                       response: { 'authenticated' => true })
    end

    it 'masks the license key' do
      expect(described_class.password_preference_keys).to include(:license_key)
    end
  end

  describe 'validations' do
    it 'requires the account number' do
      integration.preferred_account_number = nil

      expect(integration).not_to be_valid
      expect(integration.errors[:preferred_account_number]).to be_present
    end

    it 'requires the license key' do
      integration.preferred_license_key = nil

      expect(integration).not_to be_valid
      expect(integration.errors[:preferred_license_key]).to be_present
    end

    # Every document is filed against a company, so a blank code fails at the
    # first estimate rather than at save.
    it 'requires the company code' do
      integration.preferred_company_code = nil

      expect(integration).not_to be_valid
      expect(integration.errors[:preferred_company_code]).to be_present
    end

    # The dashboard picker offers two hosts, but the admin API takes a free-form
    # preferences hash — so without this an admin could point the client, and the
    # credentials, at any host they liked and read the reply back through the
    # connection test.
    it 'refuses an endpoint that is not one of Avalara own hosts' do
      integration = described_class.new(**credentials, preferred_endpoint: 'http://169.254.169.254/latest/meta-data')

      expect(integration).not_to be_valid
      expect(integration.errors[:preferred_endpoint]).to be_present
    end

    it 'accepts either host Avalara publishes' do
      [described_class::SANDBOX_ENDPOINT, described_class::PRODUCTION_ENDPOINT].each do |endpoint|
        expect(described_class.new(**credentials, preferred_endpoint: endpoint)).to be_valid
      end
    end
  end

  # Avalara publishes these two and no others, under these names — the same
  # choice the legacy extension offered, so nobody has to type a hostname.
  it 'offers the two Avalara hosts by name' do
    field = described_class.preference_json_schema.dig('properties', 'endpoint')

    expect(field['x-spree-choice-labels']).to eq(described_class::SANDBOX_ENDPOINT => 'Sandbox',
                                                 described_class::PRODUCTION_ENDPOINT => 'Production')
  end

  describe 'creating one' do
    let(:store) { @default_store }

    it 'gives the store a reason per entity use code, as the upgrade does' do
      expect { perform_enqueued_jobs { described_class.create!(credentials) } }.
        to change { store.tax_exemption_reasons.where(code: %w[A G M N W]).count }.from(0).to(5)
    end

    # A reason the merchant removed stays removed.
    it 'seeds once, not when it is switched off and on again' do
      integration = described_class.create!(credentials)
      allow(integration).to receive(:can_connect?).and_return(true)

      expect do
        integration.update!(active: true)
        integration.update!(active: false)
        integration.update!(active: true)
      end.not_to have_enqueued_job(SpreeAvalara::SeedExemptionReasonsJob)
    end
  end

  describe '#can_connect?' do
    let(:client) { instance_double(SpreeAvalara::Client) }

    before { allow(integration).to receive(:client).and_return(client) }

    it 'is true when the credentials authenticate and the account holds the company' do
      allow(client).to receive(:ping).and_return('authenticated' => true, 'version' => '26.7.0')
      allow(client).to receive(:company_exists?).with(integration.preferred_company_code).and_return(true)

      expect(integration.can_connect?).to be(true)
      expect(integration.connection_error_message).to be_nil
    end

    # A ping proves the credentials only, so a mistyped company code would
    # otherwise surface at the first checkout.
    it 'refuses a company code the account does not hold, naming it' do
      allow(client).to receive(:ping).and_return('authenticated' => true)
      allow(client).to receive(:company_exists?).and_return(false)

      expect(integration.can_connect?).to be(false)
      expect(integration.connection_error_message).to eq(
        "Company code #{integration.preferred_company_code} was not found in this Avalara account"
      )
    end

    it 'does not look for the company when the credentials are rejected' do
      allow(client).to receive(:ping).and_return('authenticated' => false)
      allow(client).to receive(:company_exists?)

      integration.can_connect?

      expect(client).not_to have_received(:company_exists?)
    end

    # A rejected key still answers 200, so a successful response has to be read.
    it 'reports invalid credentials when AvaTax answers but does not authenticate' do
      allow(client).to receive(:ping).and_return('authenticated' => false)

      expect(integration.can_connect?).to be(false)
      expect(integration.connection_error_message).to eq('Invalid credentials')
    end

    it 'passes on the reason Avalara gave' do
      allow(client).to receive(:ping).and_raise(
        SpreeAvalara::RequestError.new('Authentication Incomplete.', status: 401,
                                       details: { 'message' => 'Authentication Incomplete.' })
      )

      expect(integration.can_connect?).to be(false)
      expect(integration.connection_error_message).to eq('Authentication Incomplete.')
    end

    it 'falls back to a generic message when Avalara refuses without explaining' do
      allow(client).to receive(:ping).and_raise(
        SpreeAvalara::RequestError.new('AvaTax request failed with status 500', status: 500)
      )

      expect(integration.can_connect?).to be(false)
      expect(integration.connection_error_message).to eq('Could not connect to AvaTax')
    end

    it 'falls back to a generic message on a response it cannot read' do
      allow(client).to receive(:ping).and_return('<html>Bad Gateway</html>')

      expect(integration.can_connect?).to be(false)
      expect(integration.connection_error_message).to eq('Could not connect to AvaTax')
    end

    # Nothing answered, so the network error is the only actionable detail.
    it 'surfaces the transport failure when AvaTax is unreachable' do
      allow(client).to receive(:ping).and_raise(
        SpreeAvalara::RequestError.new('connection refused', status: nil)
      )

      expect(integration.can_connect?).to be(false)
      expect(integration.connection_error_message).to eq('connection refused')
    end

    it 'surfaces an unexpected failure rather than raising into a save' do
      allow(client).to receive(:ping).and_raise(ArgumentError, 'endpoint is not a URL')

      expect(integration.can_connect?).to be(false)
      expect(integration.connection_error_message).to eq('endpoint is not a URL')
    end
  end

  describe 'verify before activate' do
    it 'blocks activation when the connection fails' do
      allow(integration).to receive(:can_connect?).and_return(false)
      integration.active = true

      expect(integration).not_to be_valid
      expect(integration.errors[:base]).to be_present
    end

    context 'when the integration is active' do
      let(:connected) do
        described_class.create!(credentials).tap { |record| record.update_column(:active, true) }
      end

      it 'refuses a company code the account does not hold, keeping the stored one' do
        code = connected.preferred_company_code
        allow(connected).to receive(:can_connect?) do
          connected.connection_error_message = 'Company code NOPE was not found in this Avalara account'
          false
        end

        expect(connected.update(preferred_company_code: 'NOPE')).to be(false)
        expect(connected.errors[:base]).to include('Company code NOPE was not found in this Avalara account')
        expect(connected.reload.preferred_company_code).to eq(code)
      end

      %i[account_number license_key endpoint company_code].each do |key|
        it "checks the connection again when #{key} changes" do
          expect(described_class.connection_preferences).to include(key)
        end
      end

      it 'rebuilds its client when the details change, so the check asks with the new ones' do
        first = connected.client
        expect(connected.client).to be(first)

        connected.preferred_company_code = 'NOPE'

        expect(connected.client).not_to be(first)
        expect(connected.client.company_code).to eq('NOPE')
      end

      it 'makes no call to Avalara when only a setting such as logging changes' do
        expect(connected).not_to receive(:can_connect?)

        connected.update!(preferred_logging_enabled: true, preferred_document_recording: 'save')
      end
    end
  end

  describe '.active_for' do
    it 'finds the store\'s connected integration' do
      connected = described_class.create!(credentials).tap { |record| record.update_column(:active, true) }

      expect(described_class.active_for(@default_store)).to eq(connected)
    end

    it 'ignores credentials that are on file but not connected' do
      described_class.create!(credentials)

      expect(described_class.active_for(@default_store)).to be_nil
    end

    it 'has no opinion without a store' do
      expect(described_class.active_for(nil)).to be_nil
    end
  end

  describe '.active_for!' do
    it 'returns the connected integration' do
      connected = described_class.create!(credentials).tap { |record| record.update_column(:active, true) }

      expect(described_class.active_for!(@default_store)).to eq(connected)
    end

    # Fail closed: a market pointing at Avalara with nothing connected must not
    # quietly calculate no tax.
    it 'raises when the store has none' do
      expect { described_class.active_for!(@default_store) }.to raise_error(SpreeAvalara::NotConfiguredError)
    end
  end

  # What the dashboard's integrations gallery renders the card and its
  # credential form from.
  describe 'admin discovery' do
    subject(:entry) { Spree::Integration.discovery_entries.detect { |candidate| candidate[:type] == 'avalara' } }

    it 'describes the card' do
      expect(entry[:name]).to eq('Avalara AvaTax')
      expect(entry[:group]).to eq('tax')
      expect(entry[:logo_url]).to be_present
      expect(entry[:description]).to be_present
    end

    it 'describes the credential form without leaking the secret default' do
      properties = entry[:schema]['properties']

      expect(properties.size).to eq(8)
      expect(properties['license_key']).to include('x-spree-secret' => true)
      expect(properties['license_key']).not_to have_key('default')
    end
  end
end
