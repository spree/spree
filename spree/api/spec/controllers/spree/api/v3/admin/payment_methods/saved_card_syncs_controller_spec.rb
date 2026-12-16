require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::PaymentMethods::SavedCardSyncsController, type: :controller do
  render_views

  include_context 'API v3 Admin authenticated'

  let(:payment_method) { create(:credit_card_payment_method, store: store) }

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    it_behaves_like 'a list without N+1 queries' do
      subject { get :index, params: { payment_method_id: payment_method.prefixed_id }, as: :json }

      let!(:syncs) { create_list(:saved_card_sync, 2, store: store, payment_method: payment_method, status: 'completed') }
    end

    it "lists the method's runs, newest first" do
      older = create(:saved_card_sync, store: store, payment_method: payment_method, status: 'completed', created_at: 1.day.ago)
      newer = create(:saved_card_sync, store: store, payment_method: payment_method)
      create(:saved_card_sync, store: store, payment_method: create(:credit_card_payment_method, store: store))

      get :index, params: { payment_method_id: payment_method.prefixed_id }, as: :json

      expect(json_response['data'].pluck('id')).to eq([newer.prefixed_id, older.prefixed_id])
    end

    it "cannot reach another store's payment method" do
      foreign = create(:credit_card_payment_method, store: create(:store))

      get :index, params: { payment_method_id: foreign.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'GET #show' do
    let(:sync) do
      create(:saved_card_sync, store: store, payment_method: payment_method, status: 'completed',
                               unmatched_customers: [{ 'email' => 'old@example.com', 'profile_id' => 'cus_1', 'reason' => 'no_customer' }])
    end

    it 'shows the report' do
      get :show, params: { payment_method_id: payment_method.prefixed_id, id: sync.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).to include('status' => 'completed', 'payment_method_id' => payment_method.prefixed_id)
      expect(json_response['unmatched_customers']).to eq([{ 'email' => 'old@example.com', 'profile_id' => 'cus_1', 'reason' => 'no_customer' }])
    end

    it 'is not found under another payment method' do
      other = create(:credit_card_payment_method, store: store)

      get :show, params: { payment_method_id: other.prefixed_id, id: sync.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end

    context 'with a secret API key that may read settings but not customers' do
      let(:headers) { { 'x-spree-api-key' => api_key.plaintext_token } }
      let(:api_key) { create(:api_key, :secret, store: store, scopes: %w[read_settings]) }

      it 'is refused, since the report lists customer emails' do
        get :show, params: { payment_method_id: payment_method.prefixed_id, id: sync.prefixed_id }, as: :json

        expect(response).to have_http_status(:forbidden)
        expect(json_response['error']['details']['required_permission']).to eq('read_customers')
      end
    end
  end
end
