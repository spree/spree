require 'spec_helper'

RSpec.describe SpreeEasyPost::Integration do
  subject(:integration) do
    described_class.new(store: @default_store, preferences: { api_key: 'EZTK-test' })
  end

  it 'masks the api key as a password preference' do
    expect(described_class.password_preference_keys).to include(:api_key)
  end

  it 'checks the connection again when the api key of an active integration changes' do
    expect(described_class.connection_preferences).to eq(%i[api_key])
  end

  it 'rebuilds its client when the api key changes, and keeps it otherwise' do
    first = integration.client
    expect(integration.client).to be(first)

    integration.preferred_api_key = 'EZTK-other'

    expect(integration.client).not_to be(first)
  end

  describe '#can_connect?' do
    let(:address_service) { double(create: double(id: 'adr_1')) }
    let(:client) { instance_double(EasyPost::Client, address: address_service) }

    before { allow(integration).to receive(:client).and_return(client) }

    it 'is true when the authenticated call succeeds' do
      expect(integration.can_connect?).to be(true)
    end

    # Account-management endpoints reject test keys outright; the check must
    # use a call both modes allow so a merchant can connect a test key.
    it 'verifies through an address create, not a production-only endpoint' do
      integration.can_connect?

      expect(address_service).to have_received(:create).with(described_class::VERIFICATION_ADDRESS)
    end

    it 'captures the vendor message on failure' do
      allow(address_service).to receive(:create).
        and_raise(EasyPost::Errors::EasyPostError.new('unauthorized'))

      expect(integration.can_connect?).to be(false)
      expect(integration.connection_error_message).to eq('unauthorized')
    end
  end

  # Real client, HTTP played back from spec/vcr — exercises the SDK request
  # path the stubs above bypass. Re-record with EASYPOST_TEST_API_KEY set.
  describe 'API contract (VCR)' do
    subject(:integration) do
      described_class.new(store: @default_store,
                          preferences: { api_key: ENV.fetch('EASYPOST_TEST_API_KEY', 'EZTK-recorded') })
    end

    it 'connects with a valid key' do
      VCR.use_cassette('verify_api_key') do
        expect(integration.can_connect?).to be(true)
      end
    end

    # Deliberately invalid, never the env key — re-recording this cassette
    # must capture a real 401, not another success.
    it 'captures the vendor message on a rejected key' do
      rejected = described_class.new(store: @default_store, preferences: { api_key: 'EZTK-invalid-key' })

      VCR.use_cassette('verify_api_key_unauthorized') do
        expect(rejected.can_connect?).to be(false)
        expect(rejected.connection_error_message).to be_present
      end
    end
  end
end
