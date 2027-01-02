require 'spec_helper'

RSpec.describe Spree::Api::V3::Idempotent, type: :controller do
  use_record_fixtures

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

        other_customer = spree_customers(:jane)
        request.headers['Authorization'] = "Bearer #{Spree::Api::V3::TestingSupport.generate_jwt(other_customer)}"

        expect { post :create }.to change(Spree::Cart, :count).by(1)
        expect(response.headers['Idempotent-Replayed']).to be_nil
        expect(json_response['id']).not_to eq(first_response['id'])
      end

      it 'replays to the same customer once their access token was renewed' do
        request.headers['Idempotency-Key'] = idempotency_key
        post :create
        first_response = json_response

        request.headers['Authorization'] = "Bearer #{Spree::Api::V3::TestingSupport.generate_jwt(user)}"

        expect { post :create }.not_to change(Spree::Cart, :count)
        expect(response.headers['Idempotent-Replayed']).to eq('true')
        expect(json_response['id']).to eq(first_response['id'])
      end

      # The link made at hour 0 runs out at hour 48, before the answer does.
      it 'replays an answer first given long after the key was first used' do
        request.headers['Idempotency-Key'] = idempotency_key
        calls = 0
        allow(controller).to receive(:create).and_wrap_original do |original|
          next original.call unless (calls += 1) == 1

          controller.send(:render_error, code: 'processing_error', message: 'Down', status: :service_unavailable)
        end
        post :create

        [47, 49].each do |hour|
          travel hour.hours do
            request.headers['Authorization'] = "Bearer #{Spree::Api::V3::TestingSupport.generate_jwt(user)}"
            post :create
          end
        end

        expect(response.headers['Idempotent-Replayed']).to eq('true')
        expect(calls).to eq(2)
      end

      # The Store API serves guests too, so a token that has run out is ignored
      # rather than refused, and the request goes ahead without a customer.
      it 'replays to the same token after it has run out' do
        request.headers['Idempotency-Key'] = idempotency_key
        post :create
        first_response = json_response

        travel 2.hours do
          expect { post :create }.not_to change(Spree::Cart, :count)
        end
        expect(response.headers['Idempotent-Replayed']).to eq('true')
        expect(json_response['id']).to eq(first_response['id'])
      end

      it 'turns away a renewed token while the first request still runs' do
        request.headers['Idempotency-Key'] = idempotency_key
        post :create
        stored_key = controller.instance_variable_get(:@idempotency_cache_key)
        Rails.cache.delete(stored_key)
        Rails.cache.write("#{stored_key}:lock", 'the-first-request')

        request.headers['Authorization'] = "Bearer #{Spree::Api::V3::TestingSupport.generate_jwt(user)}"

        expect { post :create }.not_to change(Spree::Cart, :count)
        expect(response).to have_http_status(:conflict)
        expect(json_response['error']['code']).to eq('idempotency_key_in_progress')
      end

      it 'rejects keys longer than 255 characters' do
        request.headers['Idempotency-Key'] = 'a' * 256

        post :create
        expect(response).to have_http_status(:bad_request)
        expect(json_response['error']['code']).to eq('invalid_request')
      end

      describe 'a key in use by another request' do
        before do
          request.headers['Idempotency-Key'] = idempotency_key

          # Another request has claimed the key and is still running.
          allow(Rails.cache).to receive(:write).and_wrap_original do |original, key, value, **options|
            options[:unless_exist] ? false : original.call(key, value, **options)
          end
          allow(Rails.cache).to receive(:read).and_wrap_original do |original, key, **options|
            key.to_s.end_with?(':lock') ? 'held-by-another-request' : original.call(key, **options)
          end
        end

        it 'turns the retry away instead of running the action twice' do
          expect { post :create }.not_to change(Spree::Cart, :count)
          expect(response).to have_http_status(:conflict)
          expect(response.headers['Retry-After']).to eq('1')
          expect(json_response['error']['code']).to eq('idempotency_key_in_progress')
        end

        it 'does not store the refusal as the key\'s answer' do
          post :create

          expect(Rails.cache).not_to have_received(:write).with(a_string_starting_with('spree:idempotency:'), hash_including(:fingerprint), anything)
        end
      end

      it 'releases the key once the request has finished' do
        request.headers['Idempotency-Key'] = idempotency_key
        post :create

        expect(Rails.cache.instance_variable_get(:@data).keys.grep(/:lock\z/)).to be_empty
      end

      describe 'behind a request-local cache' do
        # Reads through read_serialized_entry, as RedisCacheStore,
        # MemCacheStore and Solid Cache do, so the local cache records misses.
        # (MemoryStore reads its own data and never does.)
        let(:serialized_store) do
          stub_const('SerializedCacheStore', Class.new(ActiveSupport::Cache::Store) do
            prepend ActiveSupport::Cache::Strategy::LocalCache

            def initialize(...)
              super
              @entries = {}
            end

            private

            def read_serialized_entry(key, **) = @entries[key]

            def read_entry(key, **options) = deserialize_entry(read_serialized_entry(key, **options), **options)

            def write_entry(key, entry, unless_exist: false, **options)
              payload = serialize_entry(entry, **options)
              current = @entries[key]
              return false if unless_exist && current && !deserialize_entry(current).expired?

              @entries[key] = payload
              write_serialized_entry(key, payload, **options)
              true
            end

            def write_serialized_entry(*, **) = true

            def delete_entry(key, **) = !@entries.delete(key).nil?
          end).new
        end

        before do
          Rails.cache = serialized_store
          request.headers['Idempotency-Key'] = idempotency_key
        end

        it 'replays an answer stored after its first lookup missed' do
          post :create
          first_response = json_response
          stored_key = controller.instance_variable_get(:@idempotency_cache_key)
          answer = Rails.cache.read(stored_key)
          Rails.cache.delete(stored_key)

          # The first attempt stores its answer after this request's lookup
          # missed, and before this request claims the key.
          allow(controller).to receive(:claim_idempotency_key).and_wrap_original do |original|
            Rails.cache.send(:bypass_local_cache) { Rails.cache.write(stored_key, answer) }
            original.call
          end

          Rails.cache.with_local_cache do
            expect { post :create }.not_to change(Spree::Cart, :count)
          end
          expect(response.headers['Idempotent-Replayed']).to eq('true')
          expect(json_response['id']).to eq(first_response['id'])
        end
      end

      it 'still answers when the cache fails while letting go of the key' do
        request.headers['Idempotency-Key'] = idempotency_key
        allow(Rails.cache).to receive(:delete).and_raise(StandardError, 'cache unreachable')
        allow(Rails.error).to receive(:report)

        expect { post :create }.to change(Spree::Cart, :count).by(1)
        expect(response).to have_http_status(:created)
        expect(Rails.error).to have_received(:report).with(an_instance_of(StandardError), source: 'spree.api.v3.idempotency')
      end

      it 'runs a retry when the cache cannot take the claim at all' do
        request.headers['Idempotency-Key'] = idempotency_key
        allow(Rails.cache).to receive(:write).and_wrap_original do |original, key, value, **options|
          options[:unless_exist] ? false : original.call(key, value, **options)
        end

        expect { post :create }.to change(Spree::Cart, :count).by(1)
        expect(response).to have_http_status(:created)
      end

      it 'does not store an answer given after the claim was lost' do
        request.headers['Idempotency-Key'] = idempotency_key
        allow(Rails.cache).to receive(:write).and_call_original
        allow(controller).to receive(:create).and_wrap_original do |original|
          # The claim expired mid-request and a retry took the key.
          lock_key = Rails.cache.instance_variable_get(:@data).keys.grep(/:lock\z/).first
          Rails.cache.write(lock_key, 'the-retry')
          original.call
        end

        expect { post :create }.to change(Spree::Cart, :count).by(1)
        expect(Rails.cache).not_to have_received(:write).with(anything, hash_including(:fingerprint), anything)
        expect(Rails.cache.read(Rails.cache.instance_variable_get(:@data).keys.grep(/:lock\z/).first)).to eq('the-retry')
      end

      it 'releases the key when the action fails, so a retry runs' do
        request.headers['Idempotency-Key'] = idempotency_key
        calls = 0
        allow(controller).to receive(:create).and_wrap_original do |original|
          (calls += 1) == 1 ? raise(StandardError, 'gateway exploded') : original.call
        end

        begin
          post :create
        rescue StandardError
          nil
        end

        expect { post :create }.to change(Spree::Cart, :count).by(1)
        expect(response).to have_http_status(:created)
        expect(response.headers['Idempotent-Replayed']).to be_nil
      end

      {
        'a cart held by another request' => [:conflict, 'cart_already_updated'],
        'a completion in progress' => [:conflict, 'completion_in_progress'],
        'an email that was not confirmed yet' => [:unprocessable_content, 'email_confirmation_required'],
        'a rate limit' => [:too_many_requests, 'rate_limit_exceeded'],
        'a sign-in that ended' => [:unauthorized, 'authentication_required']
      }.each do |reason, (status, code)|
        it "runs a retry again after #{reason}" do
          request.headers['Idempotency-Key'] = idempotency_key
          calls = 0
          allow(controller).to receive(:create).and_wrap_original do |original|
            next original.call unless (calls += 1) == 1

            controller.send(:render_error, code: code, message: 'Try again', status: status)
          end

          post :create
          expect(response).to have_http_status(status)

          expect { post :create }.to change(Spree::Cart, :count).by(1)
          expect(response).to have_http_status(:created)
          expect(response.headers['Idempotent-Replayed']).to be_nil
        end
      end

      it 'stores a conflict that is the final answer' do
        request.headers['Idempotency-Key'] = idempotency_key
        allow(controller).to receive(:create) do
          controller.send(:render_error, code: 'payout_provider_changed', message: 'Changed', status: :conflict)
        end

        post :create
        post :create

        expect(response).to have_http_status(:conflict)
        expect(response.headers['Idempotent-Replayed']).to eq('true')
      end

      it 'does not apply to GET requests' do
        cart = spree_carts(:empty)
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
        cart = spree_carts(:empty)
        request.headers['x-spree-token'] = cart.token

        patch :update, params: { id: cart.prefixed_id, email: 'guest@example.com' }
        expect(response).to have_http_status(:ok)

        patch :update, params: { id: cart.prefixed_id, email: 'guest@example.com' }
        expect(response).to have_http_status(:ok)
        expect(response.headers['Idempotent-Replayed']).to eq('true')
      end

      it 'does not replay once the cart token that authorized the write is gone' do
        cart = spree_carts(:empty)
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

    describe 'staff signed in to the dashboard' do
      def staff_token(staff = admin_user)
        Spree::Api::V3::TestingSupport.generate_jwt(staff, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_ADMIN)
      end

      def create_group(token)
        request.headers['Authorization'] = "Bearer #{token}"
        post :create, params: { name: 'Wholesale' }, as: :json
      end

      before { request.headers['x-spree-api-key'] = nil }

      it 'replays to the same staff member once their access token was renewed' do
        create_group(staff_token)
        expect(response).to have_http_status(:created)
        first_id = json_response['id']

        expect { create_group(staff_token) }.not_to change(Spree::CustomerGroup, :count)
        expect(response.headers['Idempotent-Replayed']).to eq('true')
        expect(json_response['id']).to eq(first_id)
      end

      it 'does not replay to another staff member' do
        colleague = Spree.admin_user_class.create!(email: 'colleague@example.com', password: 'secret123')
        Spree::RoleUser.create!(user: colleague, role: Spree::Role.default_admin_role)
        create_group(staff_token)

        create_group(staff_token(colleague))

        expect(response.headers['Idempotent-Replayed']).to be_nil
      end

      # A replay comes before the scope check, so the app must not be taken
      # for the person who connected it.
      it 'does not replay to an app the staff member gave narrower access' do
        application = store.oauth_applications.create!(name: 'Assistant', redirect_uri: 'https://app.example.com/callback', confidential: false)
        app_token = Spree::OauthAccessToken.create!(
          application: application, resource_owner: admin_user, scopes: 'read_products', expires_in: 2.hours.to_i,
          resource: Spree::Api::Oauth.resource_identifier(:admin)
        )
        create_group(staff_token)

        create_group(app_token.plaintext_token)

        expect(response).to have_http_status(:forbidden)
        expect(response.headers['Idempotent-Replayed']).to be_nil
      end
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

    let(:other_seller) { spree_sellers(:northwind) }

    before do
      other_seller.add_user(seller_user, Spree::Role.create!(
                                           name: 'Seller',
                                           resource: other_seller,
                                           permissions: %w[write_products]
                                         ))
      request.headers.merge!(seller_headers)
      request.headers['Idempotency-Key'] = 'product-1'
    end

    # One person can run several sellers; an answer given for one is not
    # replayed to a request made for another.
    it 'keeps the answers for each seller apart' do
      post :create, params: { name: 'Teapot' }, as: :json
      expect(response).to have_http_status(:created)
      first_id = json_response['id']

      request.headers['X-Spree-Seller-Id'] = other_seller.prefixed_id
      post :create, params: { name: 'Teapot' }, as: :json

      expect(response).to have_http_status(:created)
      expect(response.headers['Idempotent-Replayed']).to be_nil
      expect(json_response['id']).not_to eq(first_id)
    end

    it 'replays to the same person once their access token was renewed' do
      post :create, params: { name: 'Teapot' }, as: :json
      expect(response).to have_http_status(:created)
      first_id = json_response['id']

      renewed_token = Spree::Api::V3::TestingSupport.generate_jwt(seller_user, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_SELLER)
      request.headers['Authorization'] = "Bearer #{renewed_token}"
      post :create, params: { name: 'Teapot' }, as: :json

      expect(response.headers['Idempotent-Replayed']).to eq('true')
      expect(json_response['id']).to eq(first_id)
    end
  end

  # Solid Cache locks a key's row before writing it, and a key used for the
  # first time has no row: every request that arrives in that moment reads the
  # key as free. Spree does not depend on the gem, so this store makes the same
  # gap. Threads need connections of their own to lock each other out, which
  # transactional tests do not give them, so this group creates no records.
  describe 'first requests arriving together on Solid Cache', if: ENV['DB'] == 'postgres' do
    self.use_transactional_tests = false

    around do |example|
      original_cache = Rails.cache
      example.run
    ensure
      Rails.cache = original_cache
    end

    before do
      all_have_read = Concurrent::CyclicBarrier.new(4)
      stub_const('SolidCache::Store', Class.new(ActiveSupport::Cache::MemoryStore) do
        define_method(:write) do |key, value, unless_exist: false, **options|
          next false if unless_exist && exist?(key)

          all_have_read.wait(0.5) if unless_exist
          super(key, value, **options)
        end
      end)
      Rails.cache = SolidCache::Store.new
    end

    def request_with_key
      Spree::Api::V3::Store::CartsController.new.tap do |request|
        request.instance_variable_set(:@idempotency_cache_key, 'spree:idempotency:new-key')
      end
    end

    def claim_key
      Thread.new { request_with_key.then { |request| request if request.send(:claim_idempotency_key) } }
    end

    def lock_key
      request_with_key.send(:with_idempotency_claim_lock) { true }
    end

    it 'lets one of them run, and a retry once that one let go' do
      holders = Array.new(4) { claim_key }.filter_map(&:value)
      expect(holders.size).to eq(1)

      holders.first.send(:release_idempotency_claim)
      expect(claim_key.value).to be_present
    end

    # The cache may write through the same connection, and nobody else sees
    # that row before the transaction around it is committed.
    it 'keeps others out until the transaction around the claim has ended' do
      Spree.base_class.transaction do
        expect(lock_key).to be(true)
        expect(Thread.new { lock_key }.value).to be(false)
        raise ActiveRecord::Rollback
      end
      expect(Thread.new { lock_key }.value).to be(true)
    end
  end
end
