require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Customers::StoreCreditsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let(:customer) { spree_customers(:jane) }
  let!(:store_credit) { create_store_credit(customer: customer, store: store, amount: 50.00) }

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    it 'returns the customer store credits' do
      get :index, params: { customer_id: customer.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].map { |sc| sc['id'] }).to include(store_credit.prefixed_id)
    end

    # Broken object-level authorization: the nested index must enforce the
    # caller's ability on the parent customer. A customer the caller can't view
    # is filtered out of the ability-scoped lookup, so it 404s rather than
    # leaking its existence as a 403.
    context 'with a limited-role admin that cannot read customers' do
      include_context 'API v3 Admin with custom permissions'

      let(:custom_permissions) { %w[read_products] }

      it 'cannot read another customer\'s store credits' do
        get :index, params: { customer_id: customer.prefixed_id }, as: :json

        expect(response).to have_http_status(:not_found)
      end
    end
  end

  # A role that can only VIEW customers must not be able to write to a
  # customer's nested collection. `set_parent` resolves the parent via the
  # write ability for write actions, so a view-only role can't reach the
  # customer to mutate it (404, not a leaky 403).
  describe 'write authorization with a read-only customer role' do
    include_context 'API v3 Admin with custom permissions'

    let(:custom_permissions) { %w[read_customers write_store_credits] }

    it 'allows reading the customer\'s store credits' do
      get :index, params: { customer_id: customer.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
    end

    it 'cannot create a store credit on a customer it can only view' do
      expect {
        post :create, params: {
          customer_id: customer.prefixed_id, amount: 10.0, currency: 'USD'
        }, as: :json
      }.not_to change(customer.store_credits, :count)

      expect(response).to have_http_status(:not_found)
    end
  end

  # A secret API key authorizes purely on scopes (no CanCanCan): a read-only
  # `read_store_credits` key must be rejected on any write at the scope-check
  # layer, while `write_store_credits` succeeds.
  describe 'secret API key scope enforcement on writes' do
    let(:secret_api_key) { create_api_key(name: 'API key 1', store: store, scopes: [granted_scope]) }
    let(:headers) { { 'x-spree-api-key' => secret_api_key.plaintext_token } }

    let(:create_params) do
      { customer_id: customer.prefixed_id, amount: '10.00', currency: 'USD' }
    end

    context 'with a key granting only read_store_credits' do
      let(:granted_scope) { 'read_store_credits' }

      it 'allows reading' do
        get :index, params: { customer_id: customer.prefixed_id }, as: :json

        expect(response).to have_http_status(:ok)
      end

      it 'rejects creating a store credit with 403' do
        expect {
          post :create, params: create_params, as: :json
        }.not_to change(customer.store_credits, :count)

        expect(response).to have_http_status(:forbidden)
        expect(json_response['error']['details']['required_scope']).to eq('write_store_credits')
      end
    end

    context 'with a key granting write_store_credits' do
      let(:granted_scope) { 'write_store_credits' }

      it 'allows creating a store credit' do
        expect {
          post :create, params: create_params, as: :json
        }.to change(customer.store_credits, :count).by(1)

        expect(response).to have_http_status(:created)
      end
    end
  end

  describe 'POST #create' do
    it 'creates a store credit and sets created_by' do
      expect {
        post :create, params: {
          customer_id: customer.prefixed_id,
          amount: '25.00',
          currency: 'USD',
          memo: 'Goodwill'
        }, as: :json
      }.to change(customer.store_credits, :count).by(1)

      expect(response).to have_http_status(:created)
      created = Spree::StoreCredit.find_by_prefix_id(json_response['id'])
      expect(created.created_by).to eq(admin_user)
      expect(created.amount).to eq(25.00)
      expect(created.memo).to eq('Goodwill')
    end

    # A credit issued by an integration names the key it called with, as the
    # order operations do.
    context 'with a secret API key' do
      let(:secret_api_key) { create_api_key(name: 'API key 2', store: store, scopes: %w[write_store_credits]) }
      let(:headers) { api_key_headers }

      it 'records the key as the issuer' do
        post :create, params: { customer_id: customer.prefixed_id, amount: '25.00', currency: 'USD' }, as: :json

        expect(response).to have_http_status(:created)
        expect(json_response['created_by_type']).to eq('api_key')
        expect(Spree::StoreCredit.find_by_prefix_id(json_response['id']).created_by).to eq(secret_api_key)
      end
    end
  end

  describe 'PATCH #update' do
    it 'updates memo' do
      patch :update, params: { customer_id: customer.prefixed_id, id: store_credit.prefixed_id, memo: 'Updated memo' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(store_credit.reload.memo).to eq('Updated memo')
    end

    context 'when store credit has been used' do
      before { store_credit.update_column(:amount_used, 10.00) }

      it 'rejects amount changes with 422' do
        patch :update, params: { customer_id: customer.prefixed_id, id: store_credit.prefixed_id, amount: '100.00' }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('store_credit_in_use')
      end

      it 'allows memo changes' do
        patch :update, params: { customer_id: customer.prefixed_id, id: store_credit.prefixed_id, memo: 'Still ok' }, as: :json

        expect(response).to have_http_status(:ok)
      end
    end
  end

  describe 'DELETE #destroy' do
    it 'destroys an unused store credit' do
      delete :destroy, params: { customer_id: customer.prefixed_id, id: store_credit.prefixed_id }, as: :json

      expect(response).to have_http_status(:no_content)
    end

    context 'when store credit has been used' do
      before { store_credit.update_column(:amount_used, 10.00) }

      it 'returns 422' do
        delete :destroy, params: { customer_id: customer.prefixed_id, id: store_credit.prefixed_id }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
      end
    end
  end

  # The seller's ledger row is never rewritten, so the credit it answers for
  # stays as it was issued.
  describe 'a credit that a seller\'s earning was reduced for' do
    before do
      create_seller_transfer(kind: 'refund_reversal', store_credit: store_credit, amount: -40,
                             seller: spree_sellers(:northwind), order: spree_orders(:shipped))
    end

    it 'keeps its amount' do
      patch :update, params: { customer_id: customer.prefixed_id, id: store_credit.prefixed_id, amount: '10.00' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('store_credit_taken_from_seller')
      expect(store_credit.reload.amount).to eq(50)
    end

    it 'takes a new memo sent with the amount it has' do
      patch :update, params: { customer_id: customer.prefixed_id, id: store_credit.prefixed_id, memo: 'Still ok', amount: '50.00' },
                     as: :json

      expect(response).to have_http_status(:ok)
      expect(store_credit.reload.memo).to eq('Still ok')
    end

    it 'cannot be deleted' do
      delete :destroy, params: { customer_id: customer.prefixed_id, id: store_credit.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(Spree::StoreCredit.exists?(store_credit.id)).to be(true)
    end
  end

  describe 'cross-store isolation' do
    let(:other_store) { spree_stores(:other) }
    let!(:foreign_credit) do
      create_store_credit(
        customer: create_customer(email: 'customer1@example.com', store: other_store),
        store: other_store,
        amount: 99.00
      ).
        tap { |legacy| legacy.update_column(:customer_id, customer.id) }
    end

    it 'excludes other stores\' credits from the index' do
      get :index, params: { customer_id: customer.prefixed_id }, as: :json

      ids = json_response['data'].map { |sc| sc['id'] }
      expect(ids).to include(store_credit.prefixed_id)
      expect(ids).not_to include(foreign_credit.prefixed_id)
    end

    it 'cannot show another store\'s credit' do
      get :show, params: { customer_id: customer.prefixed_id, id: foreign_credit.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end

    it 'cannot update another store\'s credit' do
      patch :update, params: { customer_id: customer.prefixed_id, id: foreign_credit.prefixed_id, memo: 'pwned' }, as: :json

      expect(response).to have_http_status(:not_found)
      expect(foreign_credit.reload.memo).not_to eq('pwned')
    end

    it 'cannot delete another store\'s credit' do
      delete :destroy, params: { customer_id: customer.prefixed_id, id: foreign_credit.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
      expect(Spree::StoreCredit.exists?(foreign_credit.id)).to be true
    end
  end
end
