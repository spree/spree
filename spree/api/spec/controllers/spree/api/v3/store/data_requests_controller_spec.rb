require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::DataRequestsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Store'

  let(:data_request) { Spree::DataRequest.create!(kind: 'access', store: store, customer: user) }
  let(:token) { data_request.generate_token_for(:confirmation) }

  before { request.headers['X-Spree-Api-Key'] = api_key.token }

  describe 'GET #show' do
    it 'shows the request to whoever holds the emailed token' do
      get :show, params: { token: token }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['id']).to eq(data_request.prefixed_id)
    end

    # The token is what reached the request's address, so this is the one
    # place the API shows the link to a finished export.
    it 'shows the export link once the file is ready' do
      Spree::DataRequests::Fulfill.call(data_request: data_request)

      get :show, params: { token: token }, as: :json

      expect(json_response['download_url']).to include(data_request.reload.download_token)
      expect(response.headers['Cache-Control']).to include('no-store')
    end

    it 'finds nothing for a token that does not match' do
      get :show, params: { token: 'not-a-token' }, as: :json

      expect(response).to have_http_status(:not_found)
    end

    it 'finds nothing for a request in another store' do
      other_store = spree_stores(:other)
      other_request = Spree::DataRequest.create!(
        kind: 'access',
        store: other_store,
        customer: Spree.customer_class.create!(email: 'customer1@example.com', password: 'secret123', first_name: 'Jane', last_name: 'Doe',
                                               store: other_store)
      )
      other_request.update_column(:customer_id, user.id)

      get :show, params: { token: other_request.generate_token_for(:confirmation) }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end
end
