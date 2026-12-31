require 'spec_helper'

RSpec.describe SpreePaypalCheckout::RequestHeaders do
  let(:header) { 'PayPal-Partner-Attribution-Id' }
  let(:value) { 'Test_BN_Code' }

  around do |example|
    previous = SpreePaypalCheckout.request_headers
    SpreePaypalCheckout.request_headers = { header => value }
    example.run
    SpreePaypalCheckout.request_headers = previous
  end

  it 'sends none of its own until the application asks for one' do
    expect(described_class.new).to be_a(CoreLibrary::HttpCallback)
    SpreePaypalCheckout.request_headers = {}
    request = CoreLibrary::HttpRequest.new(CoreLibrary::HttpMethod::POST, 'https://example.com')

    described_class.new.on_before_request(request)

    expect(request.headers).to be_empty
  end

  describe '#on_before_request' do
    it 'puts the application’s headers on the request' do
      request = CoreLibrary::HttpRequest.new(CoreLibrary::HttpMethod::POST, 'https://example.com')

      described_class.new.on_before_request(request)

      expect(request.headers[header]).to eq(value)
    end
  end

  describe 'the calls the SDK makes' do
    use_record_fixtures

    subject(:gateway) do
      SpreePaypalCheckout::Gateway.create!(
        name: 'PayPal 1',
        preferences: { client_id: ENV.fetch('PAYPAL_CLIENT_ID', 'paypal_client_id_test'),
                       client_secret: ENV.fetch('PAYPAL_CLIENT_SECRET', 'paypal_client_secret_test'), test_mode: true },
        store: @default_store
      )
    end

    let(:base) { 'https://api-m.sandbox.paypal.com' }
    let!(:token_request) do
      stub_request(:post, "#{base}/v1/oauth2/token").
        to_return(status: 200, headers: { 'Content-Type' => 'application/json' },
                  body: { access_token: 'A21AAtoken', token_type: 'Bearer', expires_in: 32_400 }.to_json)
    end

    it 'sends them on the token request' do
      gateway.request_access_token

      expect(token_request.with(headers: { header => value })).to have_been_requested
    end

    it 'sends them on a call that takes no such argument' do
      request = stub_request(:get, "#{base}/v2/checkout/orders/ORDER-1").
                to_return(status: 200, headers: { 'Content-Type' => 'application/json' },
                          body: { id: 'ORDER-1', status: 'COMPLETED' }.to_json)

      gateway.paypal_order('ORDER-1')

      expect(request.with(headers: { header => value })).to have_been_requested
    end

    # Create Order is the one endpoint with an argument of its own for this header
    it 'sends them on Create Order, whose own argument is left unset' do
      request = stub_request(:post, "#{base}/v2/checkout/orders").
                to_return(status: 201, headers: { 'Content-Type' => 'application/json' },
                          body: { id: 'ORDER-1', status: 'CREATED' }.to_json)

      gateway.send(:create_paypal_order, { intent: 'CAPTURE' })

      expect(request.with(headers: { header => value })).to have_been_requested
    end
  end
end
