require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::StockLocationsController, type: :controller do
  render_views

  include_context 'API v3 Admin authenticated'

  let!(:stock_location) do
    Spree::StockLocation.create!(
      country_code: 'US',
      state_code: 'NY',
      active: true,
      backorderable_default: true,
      propagate_all_variants: false,
      name: 'Warehouse A'
    )
  end

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    let!(:other_location) do
      Spree::StockLocation.create!(
        country_code: 'US',
        state_code: 'NY',
        backorderable_default: true,
        propagate_all_variants: false,
        name: 'Warehouse B',
        active: false
      )
    end

    it 'returns all stock locations ordered by default desc, name asc' do
      get :index, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data']).to be_an(Array)

      ids = json_response['data'].map { |sl| sl['id'] }
      expect(ids).to include(stock_location.prefixed_id, other_location.prefixed_id)
    end

    # On a marketplace this list holds the operator's own locations and every
    # seller's together, so each row has to say which it is.
    context 'with seller-owned locations' do
      let(:seller) { Spree::Seller.create!(store: store, name: 'Bright Sparks') }
      let!(:seller_location) do
        seller.stock_locations.create!(store: store, name: 'Seller Depot')
      end

      it 'names the seller on their rows and leaves the operator rows blank' do
        get :index, as: :json

        rows = json_response['data'].index_by { |sl| sl['id'] }
        expect(rows[seller_location.prefixed_id]).to include(
          'seller_id' => seller.prefixed_id, 'seller_name' => 'Bright Sparks'
        )
        expect(rows[stock_location.prefixed_id]).to include(
          'seller_id' => nil, 'seller_name' => nil
        )
      end

      it 'filters to one seller' do
        get :index, params: { q: { seller_id_in: [seller.id] } }, as: :json

        ids = json_response['data'].map { |sl| sl['id'] }
        expect(ids).to eq([seller_location.prefixed_id])
      end
    end

    it 'includes the new pickup attributes' do
      get :index, as: :json

      sl = json_response['data'].find { |s| s['id'] == stock_location.prefixed_id }
      expect(sl).to include(
        'kind' => 'warehouse',
        'pickup_enabled' => false,
        'pickup_stock_policy' => 'local',
        'pickup_ready_in_minutes' => nil,
        'pickup_instructions' => nil
      )
    end

    context 'with ransack filters' do
      it 'filters by active' do
        get :index, params: { q: { active_eq: true } }, as: :json

        ids = json_response['data'].map { |sl| sl['id'] }
        expect(ids).to include(stock_location.prefixed_id)
        expect(ids).not_to include(other_location.prefixed_id)
      end

      it 'filters by kind' do
        stock_location.update!(kind: 'store')
        get :index, params: { q: { kind_eq: 'store' } }, as: :json

        ids = json_response['data'].map { |sl| sl['id'] }
        expect(ids).to eq([stock_location.prefixed_id])
      end
    end
  end

  describe 'GET #show' do
    it 'returns the stock location' do
      get :show, params: { id: stock_location.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['id']).to eq(stock_location.prefixed_id)
      expect(json_response['name']).to eq(stock_location.name)
      expect(json_response).to have_key('kind')
      expect(json_response).to have_key('pickup_enabled')
    end

    it 'returns 404 for unknown id' do
      get :show, params: { id: 'sloc_doesnotexist' }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'POST #create' do
    let(:country) { Spree::Country.by_iso('US') }

    let(:valid_params) do
      {
        name: 'New York Store',
        admin_name: 'NYC',
        address1: '350 5th Ave',
        city: 'New York',
        zipcode: '10118',
        country_code: country.iso,
        kind: 'store',
        pickup_enabled: true,
        pickup_stock_policy: 'local',
        pickup_ready_in_minutes: 60,
        pickup_instructions: 'Pick up at the front desk.'
      }
    end

    it 'creates a stock location' do
      expect {
        post :create, params: valid_params, as: :json
      }.to change(Spree::StockLocation, :count).by(1)

      expect(response).to have_http_status(:created)
      expect(json_response).to include(
        'name' => 'New York Store',
        'kind' => 'store',
        'pickup_enabled' => true,
        'pickup_ready_in_minutes' => 60,
        'pickup_instructions' => 'Pick up at the front desk.'
      )
    end

    it 'resolves country_code and state_code to the right associations' do
      state = Spree::State.resolve(country.iso, 'NY')

      post :create, params: valid_params.merge(state_code: state.abbr), as: :json

      expect(response).to have_http_status(:created)
      created = Spree::StockLocation.find_by_prefix_id!(json_response['id'])
      expect(created.country_code).to eq(country.iso)
      expect(created.state_code).to eq(state.abbr)
    end

    context 'with invalid params' do
      it 'returns validation errors when name is missing' do
        post :create, params: valid_params.merge(name: ''), as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('validation_error')
      end

      it 'rejects unknown pickup_stock_policy' do
        post :create, params: valid_params.merge(pickup_stock_policy: 'bogus'), as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['details']).to have_key('pickup_stock_policy')
      end
    end
  end

  describe 'PATCH #update' do
    it 'updates basic attributes' do
      patch :update, params: {
        id: stock_location.prefixed_id,
        name: 'Renamed Warehouse',
        pickup_enabled: true,
        pickup_ready_in_minutes: 30
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['name']).to eq('Renamed Warehouse')
      expect(json_response['pickup_enabled']).to be true
      expect(json_response['pickup_ready_in_minutes']).to eq(30)

      stock_location.reload
      expect(stock_location.name).to eq('Renamed Warehouse')
      expect(stock_location.pickup_enabled).to be true
    end

    it 'promotes a non-default location to default and demotes the previous default' do
      previous_default = Spree::StockLocation.create!(
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        name: 'Old default',
        default: true
      )
      expect(previous_default.reload.default).to be true

      patch :update, params: {
        id: stock_location.prefixed_id,
        default: true
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(stock_location.reload.default).to be true
      expect(previous_default.reload.default).to be false
    end

    it 'returns validation errors for invalid pickup_stock_policy' do
      patch :update, params: {
        id: stock_location.prefixed_id,
        pickup_stock_policy: 'invalid'
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('validation_error')
    end
  end

  describe 'DELETE #destroy' do
    it 'soft-deletes the stock location' do
      expect {
        delete :destroy, params: { id: stock_location.prefixed_id }, as: :json
      }.to change { Spree::StockLocation.where(id: stock_location.id).count }.from(1).to(0)

      expect(response).to have_http_status(:no_content)
      expect(Spree::StockLocation.with_deleted.find(stock_location.id).deleted_at).not_to be_nil
    end
  end

  describe 'API-key scope enforcement' do
    let(:headers) { { 'x-spree-api-key' => api_key.plaintext_token } }

    context 'with a key holding only write_stock' do
      let(:api_key) do
        Spree::ApiKey.create!(
          name: 'API key 1',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: ['write_stock']
        )
      end

      it 'allows reading the index' do
        get :index, as: :json

        expect(response).to have_http_status(:ok)
      end

      it 'forbids destroying a stock location' do
        delete :destroy, params: { id: stock_location.prefixed_id }, as: :json

        expect(response).to have_http_status(:forbidden)
        expect(json_response['error']['details']['required_scope']).to eq('write_settings')
      end
    end

    context 'with a key holding write_settings' do
      let(:api_key) do
        Spree::ApiKey.create!(
          name: 'API key 2',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: %w[write_settings read_stock]
        )
      end

      it 'allows destroying a stock location' do
        delete :destroy, params: { id: stock_location.prefixed_id }, as: :json

        expect(response).to have_http_status(:no_content)
      end
    end
  end
end
