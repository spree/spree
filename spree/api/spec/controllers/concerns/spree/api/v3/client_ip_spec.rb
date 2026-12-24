require 'spec_helper'

RSpec.describe Spree::Api::V3::ClientIp, type: :controller do
  controller(Spree::Api::V3::Store::BaseController) do
    def index
      render json: { client_ip: client_ip, without_buyer: server_side_request_without_buyer? }
    end
  end

  include_context 'API v3 Store'

  let(:server_side_key) { Spree::ApiKey.create!(name: 'API key 1', key_type: 'publishable', server_side: true, store: store) }

  def client_ip_for(key, buyer_ip = nil)
    request.headers['X-Spree-Api-Key'] = key.token
    request.headers['X-Spree-Buyer-IP'] = buyer_ip if buyer_ip
    get :index
    json_response
  end

  context 'with a server-side key' do
    it 'returns the buyer address from the header' do
      expect(client_ip_for(server_side_key, '203.0.113.7')[:client_ip]).to eq('203.0.113.7')
    end

    it 'accepts an IPv6 address and normalizes it' do
      expect(client_ip_for(server_side_key, '2001:DB8:0:0::1')[:client_ip]).to eq('2001:db8::1')
    end

    it 'folds an IPv4-mapped IPv6 address into its IPv4 form' do
      expect(client_ip_for(server_side_key, '::ffff:203.0.113.7')[:client_ip]).to eq('203.0.113.7')
    end

    it 'ignores surrounding whitespace' do
      expect(client_ip_for(server_side_key, ' 203.0.113.7 ')[:client_ip]).to eq('203.0.113.7')
    end

    [
      '203.0.113.7, 198.51.100.1',
      '203.0.113.7:8080',
      '[2001:db8::1]:443',
      '[2001:db8::1]',
      '203.0.113.0/24',
      '203.0.113',
      '203.0.113.256',
      '0203.0.113.7',
      'fe80::1%eth0',
      'localhost',
      'unknown'
    ].each do |value|
      it "refuses #{value.inspect}" do
        client_ip_for(server_side_key, value)

        expect(response).to have_http_status(:bad_request)
        expect(json_response.dig(:error, :code)).to eq('invalid_request')
      end
    end

    it 'counts a request without the header as the server itself' do
      expect(client_ip_for(server_side_key)).to include(client_ip: '0.0.0.0', without_buyer: true)
    end

    it 'does not treat a malformed header as a request without a buyer' do
      request.headers['X-Spree-Api-Key'] = server_side_key.token
      request.headers['X-Spree-Buyer-IP'] = 'unknown'

      expect(controller.send(:server_side_request_without_buyer?)).to be(false)
    end
  end

  context 'with a key that is not server-side' do
    it 'ignores the header' do
      expect(client_ip_for(api_key, '203.0.113.7')).to include(client_ip: '0.0.0.0', without_buyer: false)
    end

    it 'ignores a malformed header instead of refusing it' do
      expect(client_ip_for(api_key, '203.0.113.7, 10.0.0.1')).to include(client_ip: '0.0.0.0')
      expect(response).to have_http_status(:ok)
    end
  end

  context 'with a revoked server-side key' do
    it 'ignores the header' do
      server_side_key.revoke!
      request.headers['X-Spree-Api-Key'] = server_side_key.token
      request.headers['X-Spree-Buyer-IP'] = '203.0.113.7'
      get :index

      expect(response).to have_http_status(:unauthorized)
      expect(controller.send(:client_ip)).to eq('0.0.0.0')
    end
  end

  it 'is honored only by the Store API' do
    expect(Spree::Api::V3::Store::BaseController.accepts_buyer_ip).to be(true)
    expect(Spree::Api::V3::Store::ResourceController.accepts_buyer_ip).to be(true)
    expect(Spree::Api::V3::Admin::BaseController.accepts_buyer_ip).to be(false)
    expect(Spree::Api::V3::Admin::ResourceController.accepts_buyer_ip).to be(false)
    expect(Spree::Api::V3::Seller::BaseController.accepts_buyer_ip).to be(false)
  end
end
