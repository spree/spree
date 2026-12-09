require 'spec_helper'

RSpec.describe Spree::Api::V3::Idempotent, type: :controller do
  describe Spree::Api::V3::Store::CartsController do
    render_views

    include_context 'API v3 Store'

    around do |example|
      original_cache = Rails.cache
      Rails.cache = ActiveSupport::Cache::MemoryStore.new
      example.run
    ensure
      Rails.cache = original_cache
    end

    before do
      request.headers['X-Spree-Api-Key'] = api_key.token
    end

    describe 'idempotency' do
      let(:idempotency_key) { SecureRandom.uuid }

      before { request.headers['Authorization'] = "Bearer #{jwt_token}" }

      it 'processes normally without Idempotency-Key header' do
        expect { post :create }.to change(Spree::Cart, :count).by(1)
        expect(response).to have_http_status(:created)
        expect(response.headers['Idempotent-Replayed']).to be_nil
      end

      it 'caches and replays the response for duplicate requests' do
        request.headers['Idempotency-Key'] = idempotency_key

        expect { post :create }.to change(Spree::Cart, :count).by(1)
        expect(response).to have_http_status(:created)
        first_response = json_response

        expect { post :create }.not_to change(Spree::Cart, :count)
        expect(response).to have_http_status(:created)
        expect(response.headers['Idempotent-Replayed']).to eq('true')
        expect(json_response['id']).to eq(first_response['id'])
      end

      it 'rejects reuse of the same key with different request parameters' do
        request.headers['Idempotency-Key'] = idempotency_key

        post :create
        expect(response).to have_http_status(:created)

        post :create, params: { metadata: { source: 'mobile' } }
        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('idempotency_key_reused')
      end

      it 'replays an unchanged query without creating another cart' do
        request.headers['Idempotency-Key'] = idempotency_key
        request.query_string = 'source=mobile'

        post :create
        expect(response).to have_http_status(:created)
        first_response = json_response
        request.query_string = 'source=mobile'

        expect { post :create }.not_to change(Spree::Cart, :count)
        expect(response.headers['Idempotent-Replayed']).to eq('true')
        expect(json_response['id']).to eq(first_response['id'])
      end

      it 'rejects reuse of a key for a different query with the same path and body' do
        request.headers['Idempotency-Key'] = idempotency_key
        request.query_string = 'source=mobile'

        post :create
        expect(response).to have_http_status(:created)
        request.query_string = 'source=web'

        expect { post :create }.not_to change(Spree::Cart, :count)
        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('idempotency_key_reused')
      end

      it 'separates query bytes from body bytes in the fingerprint' do
        allow(request).to receive_messages(
          method: 'DELETE', path: '/api/v3/store/customers/me/tax_identifier', query_string: 'kind=eu_vat', raw_post: 'a=b:'
        )
        first_fingerprint = controller.send(:request_fingerprint)
        allow(request).to receive_messages(query_string: 'kind=eu_vat:a=b', raw_post: '')

        expect(controller.send(:request_fingerprint)).not_to eq(first_fingerprint)
      end

      it 'supports binary request bodies with a query' do
        allow(request).to receive_messages(method: 'POST', path: '/api/v3/store/carts', query_string: 'source=mobile', raw_post: "\xFF".b)

        expect(controller.send(:request_fingerprint)).to match(/\A[0-9a-f]{64}\z/)
      end

      it 'preserves the fingerprint of requests without a query' do
        allow(request).to receive_messages(method: 'POST', path: '/api/v3/store/carts', query_string: '', raw_post: '{}')

        expect(controller.send(:request_fingerprint)).to eq(Digest::SHA256.hexdigest('POST:/api/v3/store/carts:{}'))
      end

      it 'allows different idempotency keys for different requests' do
        request.headers['Idempotency-Key'] = 'key-1'
        expect { post :create }.to change(Spree::Cart, :count).by(1)

        request.headers['Idempotency-Key'] = 'key-2'
        expect { post :create }.to change(Spree::Cart, :count).by(1)
      end

      it 'scopes the cache to the caller, not to the shared publishable key' do
        request.headers['Idempotency-Key'] = idempotency_key
        post :create
        first_response = json_response

        other_customer = create(:user)
        request.headers['Authorization'] = "Bearer #{Spree::Api::V3::TestingSupport.generate_jwt(other_customer)}"

        expect { post :create }.to change(Spree::Cart, :count).by(1)
        expect(response.headers['Idempotent-Replayed']).to be_nil
        expect(json_response['id']).not_to eq(first_response['id'])
      end

      it 'rejects keys longer than 255 characters' do
        request.headers['Idempotency-Key'] = 'a' * 256

        post :create
        expect(response).to have_http_status(:bad_request)
        expect(json_response['error']['code']).to eq('invalid_request')
      end

      it 'does not apply to GET requests' do
        cart = create(:cart, store: store)
        request.headers['x-spree-token'] = cart.token
        request.headers['Idempotency-Key'] = idempotency_key

        get :show, params: { id: cart.prefixed_id }
        expect(response).to have_http_status(:ok)

        get :show, params: { id: cart.prefixed_id }
        expect(response).to have_http_status(:ok)
        expect(response.headers['Idempotent-Replayed']).to be_nil
      end
    end

    describe 'callers that share a publishable key' do
      let(:idempotency_key) { 'checkout-1' }

      before { request.headers['Idempotency-Key'] = idempotency_key }

      it 'gives two guests their own cart rather than replaying the first one' do
        expect { post :create }.to change(Spree::Cart, :count).by(1)
        expect(response).to have_http_status(:created)
        first_response = json_response

        expect { post :create }.to change(Spree::Cart, :count).by(1)
        expect(response).to have_http_status(:created)
        expect(response.headers['Idempotent-Replayed']).to be_nil
        expect(json_response['id']).not_to eq(first_response['id'])
        expect(json_response['token']).not_to eq(first_response['token'])
      end

      it 'replays for a guest that holds the cart token' do
        cart = create(:cart, store: store)
        request.headers['x-spree-token'] = cart.token

        patch :update, params: { id: cart.prefixed_id, email: 'guest@example.com' }
        expect(response).to have_http_status(:ok)

        patch :update, params: { id: cart.prefixed_id, email: 'guest@example.com' }
        expect(response).to have_http_status(:ok)
        expect(response.headers['Idempotent-Replayed']).to eq('true')
      end

      it 'does not replay once the cart token that authorized the write is gone' do
        cart = create(:cart, store: store)
        request.headers['Authorization'] = "Bearer #{jwt_token}"
        request.headers['x-spree-token'] = cart.token

        patch :update, params: { id: cart.prefixed_id, email: 'customer@example.com' }
        expect(response).to have_http_status(:ok)

        request.headers['x-spree-token'] = nil
        patch :update, params: { id: cart.prefixed_id, email: 'customer@example.com' }

        expect(response.headers['Idempotent-Replayed']).to be_nil
        expect(response).not_to have_http_status(:ok)
      end
    end
  end
  describe Spree::Api::V3::Admin::CustomerGroupsController do
    render_views

    include_context 'API v3 Admin'

    around do |example|
      original_cache = Rails.cache
      Rails.cache = ActiveSupport::Cache::MemoryStore.new
      example.run
    ensure
      Rails.cache = original_cache
    end

    before do
      request.headers.merge!(api_key_headers)
      request.headers['Idempotency-Key'] = 'group-1'
    end

    # The replay comes after authentication, so a key revoked since cannot
    # read back what it was told.
    it 'does not replay to a revoked key' do
      post :create, params: { name: 'Wholesale' }, as: :json
      expect(response).to have_http_status(:created)

      secret_api_key.revoke!
      post :create, params: { name: 'Wholesale' }, as: :json

      expect(response).to have_http_status(:unauthorized)
      expect(response.headers['Idempotent-Replayed']).to be_nil
    end

    it 'replays to the key that is still valid' do
      post :create, params: { name: 'Wholesale' }, as: :json
      post :create, params: { name: 'Wholesale' }, as: :json

      expect(response).to have_http_status(:created)
      expect(response.headers['Idempotent-Replayed']).to eq('true')
    end
  end

  describe Spree::Api::V3::Seller::ProductsController do
    render_views

    include_context 'API v3 Seller'

    around do |example|
      original_cache = Rails.cache
      Rails.cache = ActiveSupport::Cache::MemoryStore.new
      example.run
    ensure
      Rails.cache = original_cache
    end

    let(:other_seller) { create(:seller, :approved, store: store) }

    before do
      other_seller.add_user(seller_user, create(:role, name: 'Seller', resource: other_seller, permissions: %w[write_products]))
      request.headers.merge!(seller_headers)
      request.headers['Idempotency-Key'] = 'product-1'
    end

    # One person can run several sellers; an answer given for one is not
    # replayed to a request made for another.
    it 'keeps the answers for each seller apart' do
      post :create, params: { name: 'Mug' }, as: :json
      expect(response).to have_http_status(:created)
      first_id = json_response['id']

      request.headers['X-Spree-Seller-Id'] = other_seller.prefixed_id
      post :create, params: { name: 'Mug' }, as: :json

      expect(response).to have_http_status(:created)
      expect(response.headers['Idempotent-Replayed']).to be_nil
      expect(json_response['id']).not_to eq(first_id)
    end
  end
end
