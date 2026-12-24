require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::TrackingCarriersController, type: :controller do
  render_views

  let(:store) { @default_store }
  let(:secret_api_key) do
    Spree::ApiKey.create!(
      name: 'API key 1',
      server_side: false,
      key_type: 'secret',
      store: store,
      scopes: %w[read_fulfillments write_fulfillments]
    )
  end

  before { request.headers['X-Spree-Api-Key'] = secret_api_key.plaintext_token }

  describe 'GET #index' do
    it 'lists the registered carriers sorted by name' do
      get :index, as: :json

      expect(response).to have_http_status(:ok)
      carriers = json_response['data']
      # One brand, one entry per country it runs a tracking site in: the name
      # stays the brand and the country travels beside it.
      expect(carriers).to include(
        { 'id' => 'inpost', 'name' => 'InPost', 'country' => 'PL' },
        { 'id' => 'inpost_gb', 'name' => 'InPost', 'country' => 'GB' },
        { 'id' => 'ups', 'name' => 'UPS', 'country' => nil }
      )
      expect(carriers.map { |carrier| carrier['name'] }).to eq(carriers.map { |carrier| carrier['name'] }.sort)
    end

    it 'reflects carriers a host registers' do
      Spree.tracking_carriers['acme_courier'] = { name: 'Acme Courier', url: 'https://acme.test/:tracking' }

      get :index, as: :json

      expect(json_response['data']).to include('id' => 'acme_courier', 'name' => 'Acme Courier', 'country' => nil)
    ensure
      Spree.tracking_carriers.delete('acme_courier')
    end
  end
end
