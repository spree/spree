require 'spec_helper'

# Clients, tutorials and coding agents written for Spree 4 and 5 call API v1
# and v2. They need to be told the version is gone, not that a record is missing.
RSpec.describe 'Removed API versions', type: :request do
  subject(:error) { response.parsed_body['error'] }

  it 'answers a Storefront API v2 path with 410 and names API v3' do
    get '/api/v2/storefront/products'

    expect(response).to have_http_status(:gone)
    expect(error['code']).to eq('api_version_removed')
    expect(error['message']).to include('API v2 was removed in Spree 6', '/api/v3/store', '/api/v3/admin')
    expect(response.headers['X-Content-Type-Options']).to eq('nosniff')
    expect(response.headers['X-Request-Id']).to be_present
  end

  it 'answers a write to a Platform API v2 path, whatever its format' do
    post '/api/v2/platform/products.json', params: { product: { name: 'Shirt' } }

    expect(response).to have_http_status(:gone)
    expect(error['code']).to eq('api_version_removed')
  end

  it 'answers API v1 and a bare version path' do
    get '/api/v1/products'
    expect(error['message']).to include('API v1 was removed')

    get '/api/v2'
    expect(response).to have_http_status(:gone)
  end

  # Spree is mounted first. An application or another engine may still serve
  # /api/v1 or /api/v2 from routes of its own, and those must get the request.
  it 'is the last route of the host application, and not a route of the Spree engine' do
    engine_paths = Spree::Core::Engine.routes.routes.map { |route| route.path.spec.to_s }

    expect(Rails.application.routes.routes.to_a.last.path.spec.to_s).to start_with('/api/:removed_version')
    expect(engine_paths.grep(/removed_version/)).to be_empty
  end

  context 'when the application draws other routes' do
    after { Rails.application.reload_routes! }

    it 'leaves a version the application serves itself to the application' do
      Rails.application.routes.draw do
        mount Spree::Core::Engine, at: '/'
        get 'api/v1/ping', to: ->(_env) { [200, { 'content-type' => 'text/plain' }, ['pong']] }
      end

      get '/api/v1/ping'

      expect(response.body).to eq('pong')
    end

    it 'answers under the path Spree is mounted at, and nowhere else' do
      Rails.application.routes.draw { mount Spree::Core::Engine, at: '/shop' }

      get '/shop/api/v2/storefront/products'
      expect(response).to have_http_status(:gone)

      get '/api/v2/storefront/products'
      expect(response).to have_http_status(:not_found)
    end

    it 'answers only on the host Spree is mounted for' do
      Rails.application.routes.draw { mount Spree::Core::Engine, at: '/', constraints: { host: 'store.example.com' } }

      host! 'store.example.com'
      get '/api/v2/storefront/products'
      expect(response).to have_http_status(:gone)

      host! 'other.example.com'
      get '/api/v2/storefront/products'
      expect(response).to have_http_status(:not_found)
    end

    it 'answers only for the path segments the mount accepts' do
      Rails.application.routes.draw { mount Spree::Core::Engine, at: '/:locale', constraints: { locale: /en|fr/ } }

      get '/fr/api/v2/storefront/products'
      expect(response).to have_http_status(:gone)

      get '/de/api/v2/storefront/products'
      expect(response).to have_http_status(:not_found)
    end

    it 'answers only for requests a callable mount constraint accepts' do
      Rails.application.routes.draw do
        constraints(->(request) { request.host == 'store.example.com' }) { mount Spree::Core::Engine, at: '/' }
      end

      host! 'store.example.com'
      get '/api/v2/storefront/products'
      expect(response).to have_http_status(:gone)

      host! 'other.example.com'
      get '/api/v2/storefront/products'
      expect(response).to have_http_status(:not_found)
    end

    it 'answers nothing in an application that does not mount Spree' do
      Rails.application.routes.draw { get 'ping', to: ->(_env) { [200, { 'content-type' => 'text/plain' }, ['pong']] } }

      get '/api/v2/storefront/products'

      expect(response).to have_http_status(:not_found)
    end
  end

  it 'leaves API v3 and unknown versions alone' do
    get '/api/v3/store/products'
    expect(response).to have_http_status(:unauthorized)

    get '/api/v4/products'
    expect(response).to have_http_status(:not_found)
  end
end
