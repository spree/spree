require 'spec_helper'

# A client that reaches the API without its docs, and without a key, must be
# able to find out what it is talking to and where the docs are.
RSpec.describe 'API discovery', type: :request do
  use_record_fixtures

  def queries_during(&block)
    count = 0
    counter = ->(*, payload) { count += 1 unless payload[:name] == 'SCHEMA' || payload[:cached] }
    ActiveSupport::Notifications.subscribed(counter, 'sql.active_record', &block)
    count
  end

  describe 'GET /api/v3' do
    it 'lists each API without credentials or a database query' do
      expect(queries_during { get '/api/v3' }).to eq(0)

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body['version']).to eq('v3')
      expect(body['apis'].pluck('path')).to eq(
        %w[store admin seller].map { |api| "/api/v3/#{api}" }
      )
      expect(body['links']).to eq('docs' => 'https://spreecommerce.org/docs/api-reference',
                                  'agent_docs' => 'https://spreecommerce.org/docs/llms.txt')
    end

    it 'never names the Spree version' do
      get '/api/v3'

      expect(response.body).not_to include(Spree.version)
      expect(response.headers.values.join(' ')).not_to include(Spree.version)
    end

    it 'keeps search engines out' do
      get '/api/v3'

      expect(response.headers['X-Robots-Tag']).to eq('noindex, nofollow')
    end

    it 'builds its links under the path Spree is mounted at' do
      get '/api/v3', env: { 'SCRIPT_NAME' => '/shop' }

      expect(response.parsed_body['apis'].first['path']).to eq('/shop/api/v3/store')
    end
  end

  {
    'store' => 'X-Spree-Api-Key',
    'admin' => 'sk_',
    'seller' => 'X-Spree-Seller-Id'
  }.each do |api, credential|
    describe "GET /api/v3/#{api}" do
      it 'says what the API is, how to authenticate and where its document is' do
        expect(queries_during { get "/api/v3/#{api}" }).to eq(0)

        expect(response).to have_http_status(:ok)
        body = response.parsed_body
        expect(body['description']).to be_present
        expect(body['authentication']).to include(credential)
        expect(body['links']).to include('openapi' => "/api/v3/#{api}/openapi.yaml",
                                         'docs' => 'https://spreecommerce.org/docs/api-reference',
                                         'agent_docs' => 'https://spreecommerce.org/docs/llms.txt')
        expect(response.headers['Cache-Control']).to include('public')
      end
    end

    describe "GET /api/v3/#{api}/openapi.yaml" do
      after { Spree::Api::ReferenceDocument.reset! }

      it 'serves the packaged document, cacheable and revalidated by ETag' do
        get "/api/v3/#{api}/openapi.yaml"

        expect(response).to have_http_status(:ok)
        expect(response.media_type).to eq('application/yaml')
        expect(response.body).to eq(Spree::Api::ReferenceDocument.path(api).read)
        expect(response.headers['Cache-Control']).to include('public')
        expect(response.headers['X-Robots-Tag']).to eq('noindex, nofollow')

        get "/api/v3/#{api}/openapi.yaml", headers: { 'If-None-Match' => response.headers['ETag'] }

        expect(response).to have_http_status(:not_modified)
      end
    end
  end

  it 'reads a document once' do
    Spree::Api::ReferenceDocument.reset!
    expect(Spree::Api::ReferenceDocument).to receive(:path).with('store').once.and_call_original

    2.times { get '/api/v3/store/openapi.yaml' }
  ensure
    Spree::Api::ReferenceDocument.reset!
  end

  it 'answers 404 in the error format when the document is not packaged' do
    Spree::Api::ReferenceDocument.reset!
    allow(Spree::Api::ReferenceDocument).to receive(:path).and_return(Pathname.new('/nonexistent/store.yaml'))

    get '/api/v3/store/openapi.yaml'

    expect(response).to have_http_status(:not_found)
    expect(response.parsed_body['error']).to include('code' => 'record_not_found')
  ensure
    Spree::Api::ReferenceDocument.reset!
  end

  it 'takes no path another route answers' do
    paths = ['/api/v3'] + %w[store admin seller].flat_map { |api| ["/api/v3/#{api}", "/api/v3/#{api}/openapi.yaml"] }
    routes = Spree::Core::Engine.routes.routes.select { |route| route.verb.match?('GET') }

    taken = paths.index_with do |path|
      routes.select { |route| route.path.match(path) }.map { |route| route.defaults[:controller] }.uniq
    end

    expect(taken.values.uniq).to eq([['spree/api/v3/discovery']])
  end

  it 'answers GET and HEAD only, with forgery protection declared' do
    discovery = Spree::Core::Engine.routes.routes.select { |route| route.defaults[:controller] == 'spree/api/v3/discovery' }

    expect(discovery.size).to eq(7)
    expect(discovery.map(&:verb).uniq).to eq(['GET'])
    expect(Spree::Api::V3::DiscoveryController.forgery_protection_strategy).to eq(
      ActionController::RequestForgeryProtection::ProtectionMethods::Exception
    )

    head '/api/v3/store/openapi.yaml'

    expect(response).to have_http_status(:ok)
    expect(response.body).to be_empty
  ensure
    Spree::Api::ReferenceDocument.reset!
  end

  describe 'Link headers' do
    include_context 'API v3 Store'

    it 'point an API response at its document and docs' do
      get '/api/v3/store/products', headers: api_key_headers

      expect(response.headers['Link']).to eq(
        '</api/v3/store/openapi.yaml>; rel="service-desc"; type="application/yaml", ' \
        '<https://spreecommerce.org/docs/api-reference>; rel="service-doc"; type="text/html"'
      )
    end

    it 'are on a refused response too' do
      get '/api/v3/admin/products'

      expect(response).to have_http_status(:unauthorized)
      expect(response.headers['Link']).to include('</api/v3/admin/openapi.yaml>; rel="service-desc"')

      get '/api/v3/store/products'

      expect(response).to have_http_status(:unauthorized)
      expect(response.headers['Link']).to include('</api/v3/store/openapi.yaml>; rel="service-desc"')
    end

    context 'for a seller who names no seller' do
      include_context 'API v3 Seller'

      it 'are on the refusal' do
        get '/api/v3/seller/products', headers: seller_headers.except('X-Spree-Seller-Id')

        expect(response).to have_http_status(:forbidden)
        expect(response.headers['Link']).to include('</api/v3/seller/openapi.yaml>; rel="service-desc"')
      end
    end
  end

  # The Host header is the caller's to choose, and these responses can be
  # stored by a shared cache: a forged host must not reach any emitted URL.
  describe 'a forged host' do
    include_context 'API v3 Store'

    let(:forged) { { 'Host' => 'evil.example', 'X-Forwarded-Host' => 'evil.example' } }

    it 'appears nowhere in a response' do
      ['/api/v3', '/api/v3/store', '/api/v3/store/products'].each do |path|
        get path, headers: forged.merge(api_key_headers)

        expect(response).to have_http_status(:ok)
        expect(response.body).not_to include('evil.example')
        expect(response.headers.to_h.values.join(' ')).not_to include('evil.example')
      end
    end
  end

  describe 'a lookup by database number' do
    include_context 'API v3 Admin'

    let(:hint) { 'IDs are prefixed strings such as prod_86Rf07xd4z' }

    it 'says what an ID looks like' do
      get '/api/v3/admin/products/123', headers: api_key_headers

      expect(response).to have_http_status(:not_found)
      error = response.parsed_body['error']
      expect(error['code']).to eq('record_not_found')
      expect(error['message']).to eq('Product not found. IDs are prefixed strings such as prod_86Rf07xd4z, not database numbers.')
    end

    it 'says it for a database number sent in the body' do
      order = spree_orders(:empty)

      patch "/api/v3/admin/orders/#{order.prefixed_id}", params: { preferred_stock_location_id: '123' }, headers: api_key_headers, as: :json

      expect(response).to have_http_status(:not_found)
      expect(response.parsed_body['error']['message']).to include(hint)
    end

    it 'leaves the message alone where digits can be a real identifier' do
      publishable = { 'x-spree-api-key' => Spree::ApiKey.create!(
        name: 'API key 1',
        server_side: false,
        key_type: 'publishable',
        store: store
      ).token }

      # A product slug made of digits.
      get '/api/v3/store/products/1984', headers: publishable

      expect(response).to have_http_status(:not_found)
      expect(response.parsed_body['error']['message']).to eq('Product not found')

      # An order number made of digits.
      get '/api/v3/store/orders/123456789', headers: publishable

      expect(response).to have_http_status(:not_found)
      expect(response.parsed_body['error']['message']).not_to include(hint)
    end

    it 'leaves the message alone for a prefixed ID or a slug' do
      get "/api/v3/admin/products/#{Spree::Product.prefixed_id_for(999_999)}", headers: api_key_headers

      expect(response.parsed_body['error']['message']).to eq('Product not found')

      get '/api/v3/admin/products/no-such-product', headers: api_key_headers

      expect(response.parsed_body['error']['message']).to eq('Product not found')
    end
  end
end
