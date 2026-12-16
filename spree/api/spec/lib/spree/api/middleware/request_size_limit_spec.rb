require 'spec_helper'

RSpec.describe Spree::Api::Middleware::RequestSizeLimit do
  let(:app) { ->(env) { [200, { 'Content-Type' => 'application/json' }, ['OK']] } }
  let(:middleware) { described_class.new(app) }

  # A body with no end, as a client that never stops sending looks to the server.
  let(:endless_input) do
    Class.new do
      attr_reader :bytes_read

      def read(length)
        @bytes_read = bytes_read.to_i + length
        'a' * length
      end

      def close
        @closed = true
      end

      def closed?
        @closed == true
      end
    end.new
  end

  def env_for(path, content_length: 0)
    {
      'PATH_INFO' => path,
      'CONTENT_LENGTH' => content_length.to_s,
      'REQUEST_METHOD' => 'POST'
    }
  end

  describe '#call' do
    context 'API v3 requests' do
      it 'allows requests within the size limit' do
        status, _headers, _body = middleware.call(env_for('/api/v3/store/cart', content_length: 1024))

        expect(status).to eq(200)
      end

      it 'rejects requests exceeding the size limit' do
        large_size = Spree::Api::Config[:max_request_body_size] + 1
        status, headers, body = middleware.call(env_for('/api/v3/store/cart', content_length: large_size))

        expect(status).to eq(413)
        expect(headers['Content-Type']).to eq('application/json')

        parsed = JSON.parse(body.first)
        expect(parsed['error']['code']).to eq('request_too_large')
        expect(parsed['error']['message']).to be_present
      end

      it 'allows requests exactly at the limit' do
        exact_size = Spree::Api::Config[:max_request_body_size]
        status, _headers, _body = middleware.call(env_for('/api/v3/store/cart', content_length: exact_size))

        expect(status).to eq(200)
      end

      it 'limits a path the router reads as an API path' do
        large_size = Spree::Api::Config[:max_request_body_size] + 1

        %w[//api/v3/store/cart /api//v3/store/cart api/v3/store/cart].each do |path|
          expect(middleware.call(env_for(path, content_length: large_size)).first).to eq(413)
        end
      end

      it 'respects custom limit passed via constructor' do
        custom_middleware = described_class.new(app, limit: 500)

        status, _headers, _body = custom_middleware.call(env_for('/api/v3/store/cart', content_length: 501))
        expect(status).to eq(413)

        status, _headers, _body = custom_middleware.call(env_for('/api/v3/store/cart', content_length: 500))
        expect(status).to eq(200)
      end
    end

    context 'file uploads' do
      let(:multipart_limit) { Spree::Config[:max_multipart_upload_size] + described_class::MULTIPART_ENVELOPE }

      it 'holds POST /files to the multipart upload limit instead' do
        %w[/api/v3/admin/files /api/v3/seller/files //api/v3/admin/files].each do |path|
          expect(middleware.call(env_for(path, content_length: multipart_limit)).first).to eq(200)
          expect(middleware.call(env_for(path, content_length: multipart_limit + 1)).first).to eq(413)
        end
      end

      it 'refuses a chunked upload, whose length cannot be checked' do
        env = { 'PATH_INFO' => '/api/v3/admin/files', 'REQUEST_METHOD' => 'POST', 'HTTP_TRANSFER_ENCODING' => 'chunked' }

        expect(middleware.call(env).first).to eq(411)
      end

      it 'keeps the general limit for the Store API' do
        status, _headers, _body = middleware.call(env_for('/api/v3/store/files', content_length: 1_000_000))

        expect(status).to eq(413)
      end
    end

    context 'non-API requests' do
      it 'does not limit requests to other paths' do
        status, _headers, _body = middleware.call(env_for('/admin/products', content_length: 10_000_000))

        expect(status).to eq(200)
      end
    end

    context 'requests without Content-Length' do
      let(:limit) { Spree::Api::Config[:max_request_body_size] }
      let(:app) do
        lambda do |env|
          received.replace(env.slice('CONTENT_LENGTH', 'HTTP_TRANSFER_ENCODING').merge('body' => env['rack.input']&.read))
          [200, { 'Content-Type' => 'application/json' }, ['OK']]
        end
      end
      let(:received) { {} }

      def env_without_length(body, path: '/api/v3/store/cart', **headers)
        { 'PATH_INFO' => path, 'REQUEST_METHOD' => 'POST', 'rack.input' => body.is_a?(String) ? StringIO.new(body) : body }.merge(headers)
      end

      it 'allows requests with no Content-Length header' do
        env = { 'PATH_INFO' => '/api/v3/store/cart', 'REQUEST_METHOD' => 'GET' }
        status, _headers, _body = middleware.call(env)

        expect(status).to eq(200)
      end

      it 'leaves a request with no body as it came' do
        env = env_without_length('')
        input = env['rack.input']

        expect(middleware.call(env).first).to eq(200)
        expect(env['rack.input']).to be(input)
        expect(received).to eq('body' => '')
      end

      it 'rejects a chunked body over the limit before the application reads it' do
        status, headers, body = middleware.call(env_without_length('a' * (limit + 1), 'HTTP_TRANSFER_ENCODING' => 'chunked'))

        expect(status).to eq(413)
        expect(headers['Content-Type']).to eq('application/json')
        expect(JSON.parse(body.first)['error']).to eq('code' => 'request_too_large', 'message' => 'Request body too large')
        expect(received).to be_empty
      end

      it 'rejects a body over the limit that states no length and no transfer encoding' do
        expect(middleware.call(env_without_length('a' * (limit + 1))).first).to eq(413)
        expect(received).to be_empty
      end

      it 'measures a chunked body rather than trust a Content-Length sent with it' do
        env = env_without_length('a' * (limit + 1), 'HTTP_TRANSFER_ENCODING' => 'chunked', 'CONTENT_LENGTH' => '2')

        expect(middleware.call(env).first).to eq(413)
        expect(received).to be_empty

        env = env_without_length('a' * limit, 'HTTP_TRANSFER_ENCODING' => 'chunked', 'CONTENT_LENGTH' => (limit + 1).to_s)

        expect(middleware.call(env).first).to eq(200)
        expect(received).to eq('CONTENT_LENGTH' => limit.to_s, 'body' => 'a' * limit)
      end

      it 'stops reading one byte past the limit' do
        expect(middleware.call(env_without_length(endless_input, 'HTTP_TRANSFER_ENCODING' => 'chunked')).first).to eq(413)
        expect(endless_input.bytes_read).to eq(limit + 1)
        expect(endless_input).to be_closed
      end

      it 'passes a body exactly at the limit on with its length stated' do
        body = 'a' * limit

        expect(middleware.call(env_without_length(body, 'HTTP_TRANSFER_ENCODING' => 'chunked')).first).to eq(200)
        expect(received).to eq('CONTENT_LENGTH' => limit.to_s, 'body' => body)
      end

      it 'reads on when the server hands the body over in pieces' do
        piecemeal = Class.new(StringIO) { def read(length) = super([length, 1000].min) }

        expect(middleware.call(env_without_length(piecemeal.new('a' * (limit + 1)))).first).to eq(413)
        expect(middleware.call(env_without_length(piecemeal.new('a' * limit))).first).to eq(200)
        expect(received['body'].bytesize).to eq(limit)
      end

      it 'passes a body of the length it states on as it came' do
        body = 'a' * limit

        expect(middleware.call(env_without_length(body, 'CONTENT_LENGTH' => limit.to_s)).first).to eq(200)
        expect(received).to eq('CONTENT_LENGTH' => limit.to_s, 'body' => body)
      end

      it 'measures a body rather than trust the Content-Length it states' do
        expect(middleware.call(env_without_length(endless_input, 'CONTENT_LENGTH' => '5')).first).to eq(413)
        expect(received).to be_empty
        expect(endless_input.bytes_read).to eq(limit + 1)
        expect(endless_input).to be_closed
      end

      it 'refuses a stated length over the limit without reading the body' do
        expect(middleware.call(env_without_length(endless_input, 'CONTENT_LENGTH' => (limit + 1).to_s)).first).to eq(413)
        expect(endless_input.bytes_read).to be_nil
      end

      it 'respects custom limit passed via constructor' do
        custom_middleware = described_class.new(app, limit: 500)

        expect(custom_middleware.call(env_without_length('a' * 501)).first).to eq(413)
        expect(custom_middleware.call(env_without_length('a' * 500)).first).to eq(200)
      end

      it 'does not measure requests to other paths' do
        env = env_without_length('a' * (limit + 1), path: '/admin/products', 'HTTP_TRANSFER_ENCODING' => 'chunked')

        expect(middleware.call(env).first).to eq(200)
        expect(received).to eq('HTTP_TRANSFER_ENCODING' => 'chunked', 'body' => 'a' * (limit + 1))
      end

      context 'file uploads' do
        it 'asks for a Content-Length instead of holding the file to measure it' do
          status, _headers, body = middleware.call(env_without_length(endless_input, path: '/api/v3/admin/files'))

          expect(status).to eq(411)
          expect(JSON.parse(body.first)['error']['message']).to eq('Send the file with a Content-Length header')
          expect(endless_input.bytes_read).to eq(1)
          expect(endless_input).to be_closed
        end

        it 'refuses a chunked upload without reading it' do
          env = env_without_length(endless_input, path: '/api/v3/seller/files', 'HTTP_TRANSFER_ENCODING' => 'chunked')

          expect(middleware.call(env).first).to eq(411)
          expect(endless_input.bytes_read).to be_nil
        end

        it 'lets a request with no body through to the application' do
          expect(middleware.call(env_without_length('', path: '/api/v3/admin/files')).first).to eq(200)
        end

        it 'does not read a file whose Content-Length is stated' do
          env = env_without_length(endless_input, path: '/api/v3/admin/files', 'CONTENT_LENGTH' => limit.to_s)

          expect(described_class.new(->(_env) { [200, {}, []] }).call(env).first).to eq(200)
          expect(env['rack.input']).to be(endless_input)
          expect(endless_input.bytes_read).to be_nil
        end
      end
    end

    # The whole Rails stack, as a web server that hands a chunked body through
    # without a Content-Length would call it.
    context 'in the application' do
      include_context 'API v3 Store'

      let(:limit) { Spree::Api::Config[:max_request_body_size] }

      def post_cart(body, path: '/api/v3/store/carts', **headers)
        env = Rack::MockRequest.env_for(
          "http://www.example.com#{path}",
          { method: 'POST', input: body, 'CONTENT_TYPE' => 'application/json', 'HTTP_X_SPREE_API_KEY' => api_key.token,
            'HTTP_TRANSFER_ENCODING' => 'chunked' }.merge(headers).compact
        )
        env.delete('CONTENT_LENGTH') unless headers.key?('CONTENT_LENGTH')

        actions = []
        subscriber = ->(*, payload) { actions << "#{payload[:controller]}##{payload[:action]}" }
        status, _headers, response =
          ActiveSupport::Notifications.subscribed(subscriber, 'start_processing.action_controller') { Rails.application.call(env) }
        # As a server closes it. Left open, the request's execution context
        # stays open too, and the next example's request trips over it.
        response.close if response.respond_to?(:close)
        [status, actions]
      end

      def cart_json(bytesize)
        padding = bytesize - { metadata: { padding: '' } }.to_json.bytesize
        { metadata: { padding: 'a' * padding } }.to_json
      end

      it 'refuses a chunked body over the limit before a controller runs' do
        expect(post_cart(cart_json(limit + 1))).to eq([413, []])
      end

      it 'refuses a chunked body over the limit that came with a smaller Content-Length' do
        expect(post_cart(cart_json(limit + 1), 'CONTENT_LENGTH' => '2')).to eq([413, []])
      end

      it 'refuses a body over the limit sent to a doubled-slash path the router still serves' do
        body = cart_json(limit + 1)

        expect(post_cart(body, path: '//api/v3/store/carts', 'CONTENT_LENGTH' => body.bytesize.to_s, 'HTTP_TRANSFER_ENCODING' => nil)).
          to eq([413, []])
      end

      it 'refuses a form body over the limit that states a smaller Content-Length' do
        headers = { 'CONTENT_TYPE' => 'application/x-www-form-urlencoded', 'CONTENT_LENGTH' => '2', 'HTTP_TRANSFER_ENCODING' => nil }

        expect(post_cart("metadata[padding]=#{'a' * limit}", **headers)).to eq([413, []])
      end

      it 'serves a chunked body exactly at the limit' do
        expect(post_cart(cart_json(limit))).to eq([201, ['Spree::Api::V3::Store::CartsController#create']])
      end

      context 'when Spree is mounted below the root' do
        before { Rails.application.routes.draw { mount Spree::Core::Engine, at: '/shop' } }
        after { Rails.application.reload_routes! }

        it 'limits the API where it is served' do
          expect(post_cart(cart_json(limit + 1), path: '/shop/api/v3/store/carts')).to eq([413, []])
          expect(post_cart(cart_json(limit), path: '/shop/api/v3/store/carts')).
            to eq([201, ['Spree::Api::V3::Store::CartsController#create']])
        end

        it 'holds POST /files to the multipart upload limit there too' do
          multipart_limit = Spree::Config[:max_multipart_upload_size] + described_class::MULTIPART_ENVELOPE

          expect(middleware.call(env_for('/shop/api/v3/admin/files', content_length: multipart_limit)).first).to eq(200)
          expect(middleware.call(env_for('/shop/api/v3/admin/files', content_length: multipart_limit + 1)).first).to eq(413)
        end

        it 'leaves an API path Spree is not mounted at alone' do
          expect(middleware.call(env_for('/other/api/v3/store/cart', content_length: limit + 1)).first).to eq(200)
        end

        it 'follows a mount path with a dynamic segment' do
          Rails.application.routes.draw { mount Spree::Core::Engine, at: '/:locale/shop' }

          expect(middleware.call(env_for('/en/shop/api/v3/store/cart', content_length: limit + 1)).first).to eq(413)
          expect(middleware.call(env_for('/en/other/api/v3/store/cart', content_length: limit + 1)).first).to eq(200)
        end

        it 'follows a mount path that starts with /api' do
          Rails.application.routes.draw { mount Spree::Core::Engine, at: '/api' }

          expect(middleware.call(env_for('/api/api/v3/store/cart', content_length: limit + 1)).first).to eq(413)
        end

        it 'follows a mount path whatever the case of its percent escapes' do
          Rails.application.routes.draw { mount Spree::Core::Engine, at: '/€' }

          expect(middleware.call(env_for('/%e2%82%ac/api/v3/store/cart', content_length: limit + 1)).first).to eq(413)
        end

        # Weighing a constraint means running it ahead of the limit, and one
        # such as `format` reads the body to answer.
        it 'finds the mount by its path alone, without running its constraints' do
          Rails.application.routes.draw { mount Spree::Core::Engine, at: '/shop', constraints: { format: /json/, host: 'store.example.com' } }
          env = env_for('/shop/api/v3/store/cart', content_length: limit + 1).
                merge('rack.input' => endless_input, 'CONTENT_TYPE' => 'application/json', 'HTTP_HOST' => 'other.example.com')

          expect(middleware.call(env).first).to eq(413)
          expect(endless_input.bytes_read).to be_nil
        end
      end
    end
  end
end
