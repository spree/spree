require 'spec_helper'

RSpec.describe 'Rate Limiting', type: :controller do
  describe 'secret API keys' do
    describe Spree::Api::V3::Admin::CountriesController do
      controller(Spree::Api::V3::Admin::CountriesController) {}

      render_views

      include_context 'API v3 Admin'

      before do
        request.headers['X-Spree-Api-Key'] = secret_api_key.plaintext_token
      end

      it 'counts against one API-wide bucket keyed by the digested secret key' do
        allow(Rails.cache).to receive(:increment).and_return(1)

        get :index

        digest = Spree::ApiKey.compute_token_digest(secret_api_key.plaintext_token)
        expect(Rails.cache).to have_received(:increment)
          .with("rate-limit:api_v3:#{digest}", 1, expires_in: 60.seconds)
      end

      it 'never uses the plaintext secret token as a cache key' do
        allow(Rails.cache).to receive(:increment).and_return(1)

        get :index

        expect(Rails.cache).not_to have_received(:increment)
          .with(a_string_including(secret_api_key.plaintext_token), anything, anything)
      end

      it 'refuses the request with a 429 once the limit is exceeded' do
        allow(Rails.cache).to receive(:increment)
          .and_return(Spree::Api::Config[:rate_limit_per_secret_key] + 1)

        get :index

        expect(response).to have_http_status(:too_many_requests)
        expect(json_response[:error][:code]).to eq('rate_limit_exceeded')
        expect(response.headers['Retry-After']).to eq(Spree::Api::Config[:rate_limit_window].to_s)
        expect(response.headers['X-RateLimit-Limit']).to eq(Spree::Api::Config[:rate_limit_per_secret_key].to_s)
        expect(response.headers['X-RateLimit-Remaining']).to eq('0')
      end

      it 'does not refuse requests at or under the limit' do
        allow(Rails.cache).to receive(:increment)
          .and_return(Spree::Api::Config[:rate_limit_per_secret_key])

        get :index

        expect(response).not_to have_http_status(:too_many_requests)
      end
    end
  end

  describe 'publishable API keys' do
    describe Spree::Api::V3::Store::CountriesController do
      controller(Spree::Api::V3::Store::CountriesController) {}

      render_views

      include_context 'API v3 Store'

      before do
        request.headers['X-Spree-Api-Key'] = api_key.token
      end

      it 'counts against a per-visitor bucket keyed by the key and client IP' do
        allow(Rails.cache).to receive(:increment).and_return(1)

        get :index

        expect(Rails.cache).to have_received(:increment)
          .with("rate-limit:api_v3:#{api_key.token}:0.0.0.0", 1, expires_in: 60.seconds)
      end

      it 'refuses the request with a 429 once the limit is exceeded' do
        allow(Rails.cache).to receive(:increment)
          .and_return(Spree::Api::Config[:rate_limit_per_key] + 1)

        get :index

        expect(response).to have_http_status(:too_many_requests)
        expect(json_response[:error][:code]).to eq('rate_limit_exceeded')
        expect(response.headers['X-RateLimit-Limit']).to eq(Spree::Api::Config[:rate_limit_per_key].to_s)
      end
    end
  end

  describe 'server-side publishable API keys' do
    describe Spree::Api::V3::Store::CountriesController do
      render_views

      include_context 'API v3 Store'

      let(:server_side_key) { create_api_key(name: 'API key 1', key_type: 'publishable', server_side: true, store: store) }

      before do
        request.headers['X-Spree-Api-Key'] = server_side_key.token
        allow(Rails.cache).to receive(:increment).and_return(1)
      end

      it 'counts each buyer named in X-Spree-Buyer-IP in their own bucket' do
        request.headers['X-Spree-Buyer-IP'] = '203.0.113.7'

        get :index

        expect(Rails.cache).to have_received(:increment).
          with("rate-limit:api_v3:#{server_side_key.token}:203.0.113.7", 1, expires_in: 60.seconds)
      end

      it 'applies the per-visitor ceiling to a named buyer' do
        request.headers['X-Spree-Buyer-IP'] = '203.0.113.7'
        allow(Rails.cache).to receive(:increment).and_return(Spree::Api::Config[:rate_limit_per_key] + 1)

        get :index

        expect(response).to have_http_status(:too_many_requests)
        expect(response.headers['X-RateLimit-Limit']).to eq(Spree::Api::Config[:rate_limit_per_key].to_s)
      end

      it 'counts a malformed buyer address under the connection address before refusing it' do
        request.headers['X-Spree-Buyer-IP'] = '203.0.113.7, 198.51.100.1'

        get :index

        expect(response).to have_http_status(:bad_request)
        expect(Rails.cache).to have_received(:increment).
          with("rate-limit:api_v3:#{server_side_key.token}:0.0.0.0", 1, expires_in: 60.seconds)
      end

      it 'counts requests naming no buyer in one server bucket per key' do
        get :index

        expect(Rails.cache).to have_received(:increment).
          with("rate-limit:api_v3:#{server_side_key.token}:server", 1, expires_in: 60.seconds)
        expect(Rails.cache).not_to have_received(:increment).
          with("rate-limit:api_v3:#{server_side_key.token}:0.0.0.0", anything, anything)
      end

      it 'applies the server ceiling, not the per-visitor one, to requests naming no buyer' do
        allow(Rails.cache).to receive(:increment).and_return(Spree::Api::Config[:rate_limit_per_key] + 1)

        get :index

        expect(response).not_to have_http_status(:too_many_requests)

        allow(Rails.cache).to receive(:increment).and_return(Spree::Api::Config[:rate_limit_per_server_key] + 1)

        get :index

        expect(response).to have_http_status(:too_many_requests)
        expect(response.headers['X-RateLimit-Limit']).to eq(Spree::Api::Config[:rate_limit_per_server_key].to_s)
      end
    end

    describe Spree::Api::V3::Store::CountriesController do
      render_views

      include_context 'API v3 Store'

      it 'ignores X-Spree-Buyer-IP on a key that is not server-side' do
        request.headers['X-Spree-Api-Key'] = api_key.token
        request.headers['X-Spree-Buyer-IP'] = '203.0.113.7'
        allow(Rails.cache).to receive(:increment).and_return(1)

        get :index

        expect(Rails.cache).to have_received(:increment).
          with("rate-limit:api_v3:#{api_key.token}:0.0.0.0", 1, expires_in: 60.seconds)
      end
    end

    describe Spree::Api::V3::Admin::CountriesController do
      render_views

      include_context 'API v3 Admin'

      it 'ignores X-Spree-Buyer-IP outside the Store API' do
        server_side_key = create_api_key(name: 'API key 2', key_type: 'publishable', server_side: true, store: store)
        request.headers['X-Spree-Api-Key'] = server_side_key.token
        request.headers['X-Spree-Buyer-IP'] = '203.0.113.7'
        request.headers['Authorization'] = "Bearer #{admin_jwt_token}"
        allow(Rails.cache).to receive(:increment).and_return(1)

        get :index

        expect(Rails.cache).to have_received(:increment).
          with("rate-limit:api_v3:#{server_side_key.token}:0.0.0.0", 1, expires_in: 60.seconds)
      end
    end
  end

  describe 'OAuth access tokens' do
    describe Spree::Api::V3::Admin::CountriesController do
      render_views

      include_context 'API v3 Admin'

      let(:token) do
        Spree::OauthAccessToken.create!(
          application: store.oauth_applications.create!(name: 'Agent', redirect_uri: 'https://example.test/callback', confidential: false),
          resource_owner: admin_user, scopes: 'read_all', expires_in: 2.hours.to_i,
          resource: Spree::Api::Oauth.resource_identifier(:admin)
        )
      end

      before do
        allow(Rails.cache).to receive(:increment).and_return(1)
        request.headers['Authorization'] = "Bearer #{token.plaintext_token}"
      end

      it 'counts a live token in its own bucket, named by its record' do
        get :index

        expect(response).to have_http_status(:ok)
        expect(Rails.cache).to have_received(:increment).with("rate-limit:api_v3:oauth_token:#{token.id}", 1, expires_in: 60.seconds)
      end

      it 'counts a revoked token under the client IP' do
        token.update!(revoked_at: Time.current)

        get :index

        expect(Rails.cache).to have_received(:increment).with('rate-limit:api_v3:0.0.0.0', 1, expires_in: 60.seconds)
      end

      it 'counts a made-up token under the client IP' do
        request.headers['Authorization'] = 'Bearer not-a-token'

        get :index

        expect(Rails.cache).to have_received(:increment).with('rate-limit:api_v3:0.0.0.0', 1, expires_in: 60.seconds)
      end
    end
  end

  describe 'keyless requests (admin JWT traffic)' do
    describe Spree::Api::V3::Admin::CountriesController do
      controller(Spree::Api::V3::Admin::CountriesController) {}

      render_views

      include_context 'API v3 Admin'

      # The throttle runs before authentication, so a key nobody issued must
      # not buy a fresh bucket per request.
      %w[sk_not_a_real_key pk_not_a_real_key].each do |made_up_key|
        it "counts a made-up #{made_up_key[0, 2]}_ key under the client IP" do
          request.headers['Authorization'] = "Bearer #{admin_jwt_token}"
          request.headers['X-Spree-Api-Key'] = made_up_key
          allow(Rails.cache).to receive(:increment).and_return(1)

          get :index

          expect(Rails.cache).to have_received(:increment).
            with('rate-limit:api_v3:0.0.0.0', 1, expires_in: 60.seconds)
        end
      end

      it 'counts against a per-IP bucket when no API key is present' do
        request.headers['Authorization'] = "Bearer #{admin_jwt_token}"
        allow(Rails.cache).to receive(:increment).and_return(1)

        get :index

        expect(Rails.cache).to have_received(:increment)
          .with('rate-limit:api_v3:0.0.0.0', 1, expires_in: 60.seconds)
      end
    end
  end

  describe 'rate limit configuration' do
    it 'exposes rate_limit_per_key as a configurable preference' do
      expect(Spree::Api::Config[:rate_limit_per_key]).to eq(300)
    end

    it 'exposes rate_limit_per_secret_key as a configurable preference' do
      expect(Spree::Api::Config[:rate_limit_per_secret_key]).to eq(600)
    end

    it 'exposes rate_limit_per_server_key as a configurable preference' do
      expect(Spree::Api::Config[:rate_limit_per_server_key]).to eq(600)
    end

    it 'exposes rate_limit_login as a configurable preference' do
      expect(Spree::Api::Config[:rate_limit_login]).to eq(5)
    end

    it 'exposes rate_limit_register as a configurable preference' do
      expect(Spree::Api::Config[:rate_limit_register]).to eq(3)
    end

    it 'exposes rate_limit_refresh as a configurable preference' do
      expect(Spree::Api::Config[:rate_limit_refresh]).to eq(10)
    end

    it 'exposes rate_limit_window as a configurable preference' do
      expect(Spree::Api::Config[:rate_limit_window]).to eq(60)
    end

    it 'allows overriding rate limit values' do
      original = Spree::Api::Config[:rate_limit_per_key]
      Spree::Api::Config[:rate_limit_per_key] = 500
      expect(Spree::Api::Config[:rate_limit_per_key]).to eq(500)
    ensure
      Spree::Api::Config[:rate_limit_per_key] = original
    end
  end
end

RSpec.describe Spree::Api::V3::Store::CountriesController, 'rate limit headers', type: :controller do
  render_views

  include_context 'API v3 Store'

  let(:bucket_cache_key) { "rate-limit:api_v3:#{api_key.token}:0.0.0.0" }

  before do
    request.headers['X-Spree-Api-Key'] = api_key.token
  end

  it 'skips rate limit headers when cache has no counter' do
    get :index

    expect(response.headers['X-RateLimit-Limit']).to be_nil
    expect(response.headers['X-RateLimit-Remaining']).to be_nil
    expect(response.headers['Retry-After']).to be_nil
  end

  it 'sets X-RateLimit-Limit and X-RateLimit-Remaining headers' do
    allow(Rails.cache).to receive(:read).and_call_original
    allow(Rails.cache).to receive(:read).with(bucket_cache_key).and_return(5)

    get :index

    expect(response.headers['X-RateLimit-Limit']).to eq(Spree::Api::Config[:rate_limit_per_key].to_s)
    expect(response.headers['X-RateLimit-Remaining'].to_i).to eq(Spree::Api::Config[:rate_limit_per_key] - 5)
  end

  it 'does not set Retry-After header when under the limit' do
    allow(Rails.cache).to receive(:read).and_call_original
    allow(Rails.cache).to receive(:read).with(bucket_cache_key).and_return(5)

    get :index

    expect(response.headers['Retry-After']).to be_nil
  end

  it 'decreases X-RateLimit-Remaining based on request count' do
    allow(Rails.cache).to receive(:read).and_call_original
    allow(Rails.cache).to receive(:read).with(bucket_cache_key).and_return(10)

    get :index

    expect(response.headers['X-RateLimit-Remaining'].to_i).to eq(Spree::Api::Config[:rate_limit_per_key] - 10)
  end

  it 'sets Retry-After when limit is reached' do
    limit = Spree::Api::Config[:rate_limit_per_key]
    allow(Rails.cache).to receive(:read).and_call_original
    allow(Rails.cache).to receive(:read).with(bucket_cache_key).and_return(limit)

    get :index

    expect(response.headers['Retry-After']).to eq(Spree::Api::Config[:rate_limit_window].to_s)
    expect(response.headers['X-RateLimit-Remaining']).to eq('0')
  end
end
