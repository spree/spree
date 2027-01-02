require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::TaxRatesController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:tax_category) { Spree::TaxCategory.create!(name: 'Tax Category 1') }
  let!(:germany) { Spree::Country.by_iso('DE') }
  let!(:tax_rate) do
    Spree::TaxRate.create!(
      name: 'Tax Rate 1',
      tax_category: tax_category,
      country_code: germany&.iso,
      amount: 0.19
    )
  end

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    it 'returns the rates of the current store only' do
      other_store_rate = Spree::TaxRate.create!(
        name: 'Foreign rate', amount: 0.1, country_code: 'US', store: spree_stores(:other),
        tax_category: Spree::TaxCategory.create!(name: 'Foreign category', store: spree_stores(:other))
      )

      get :index, as: :json

      expect(response).to have_http_status(:ok)
      ids = json_response['data'].map { |rate| rate['id'] }
      expect(ids).to include(tax_rate.prefixed_id)
      expect(ids).not_to include(other_store_rate.prefixed_id)
    end
  end

  describe 'GET #show' do
    it 'returns the rate with its percentage and associations' do
      get :show, params: { id: tax_rate.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['id']).to eq(tax_rate.prefixed_id)
      expect(json_response['rate']).to eq('0.19')
      expect(json_response['rate_percent']).to eq('19')
      expect(json_response).not_to have_key('amount')
      expect(json_response).not_to have_key('included_in_price')
      expect(json_response['tax_category_id']).to eq(tax_category.prefixed_id)
      expect(json_response['country_code']).to eq('DE')
      expect(json_response['state_code']).to be_nil
      expect(json_response['state_code']).to be_nil
      expect(json_response['store_id']).to eq(@default_store.prefixed_id)
    end
  end

  describe 'POST #create' do
    let(:create_params) do
      { name: 'German VAT', rate: '0.19',
        tax_category_id: tax_category.prefixed_id, country_code: 'DE' }
    end

    it 'creates a rate bound to the current store' do
      expect { post :create, params: create_params, as: :json }.to change(Spree::TaxRate, :count).by(1)

      expect(response).to have_http_status(:created)
      expect(json_response['id']).to start_with('tax_')
      expect(Spree::TaxRate.last.store).to eq(@default_store)
    end

    it 'accepts a percentage instead of a decimal' do
      post :create, params: create_params.except(:rate).merge(rate_percent: '7'), as: :json

      expect(response).to have_http_status(:created)
      expect(Spree::TaxRate.last.amount).to eq(0.07)
    end

    it 'accepts a state-level rate by its code' do
      post :create, params: create_params.merge(state_code: 'BE'), as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['state_code']).to eq('BE')
      expect(Spree::TaxRate.last.state_code).to eq('BE')
    end

    it 'stores the jurisdiction upcased however it was sent' do
      post :create, params: create_params.merge(country_code: 'de', state_code: 'be'), as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['country_code']).to eq('DE')
      expect(json_response['state_code']).to eq('BE')
    end

    it 'rejects a tax category from another store with 404' do
      other_store_category = Spree::TaxCategory.create!(name: 'Tax Category 2', store: spree_stores(:other))

      expect {
        post :create, params: create_params.merge(tax_category_id: other_store_category.prefixed_id), as: :json
      }.not_to change(Spree::TaxRate, :count)

      expect(response).to have_http_status(:not_found)
    end

    it 'rejects a rate with no category' do
      post :create, params: create_params.except(:tax_category_id), as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe 'PATCH #update' do
    it 'updates the rate' do
      patch :update, params: { id: tax_rate.prefixed_id, rate: '0' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(tax_rate.reload.amount).to eq(0)
    end

    it 'cannot move a rate to another store' do
      other_store = spree_stores(:other)

      patch :update, params: { id: tax_rate.prefixed_id, store_id: other_store.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(tax_rate.reload.store).to eq(@default_store)
    end
  end

  describe 'DELETE #destroy' do
    it 'soft-deletes the rate' do
      delete :destroy, params: { id: tax_rate.prefixed_id }, as: :json

      expect(response).to have_http_status(:no_content)
      expect(tax_rate.reload.deleted_at).to be_present
    end
  end
end
