require 'spec_helper'
require 'openssl'
require 'socket'

# A real TLS server on loopback stands in for a public host: the name
# `shop.example` resolves to a public address, and only the socket that
# connects to that exact address is sent to the server. A request that
# reaches the server therefore went to the address the guard checked.
RSpec.describe Spree::GuardedFetch do
  public_ip = '93.184.216.34'

  let(:key) { OpenSSL::PKey::EC.generate('prime256v1') }
  let(:certificate) do
    cert = OpenSSL::X509::Certificate.new
    cert.version = 2
    cert.serial = 1
    cert.subject = cert.issuer = OpenSSL::X509::Name.parse('/CN=shop.example')
    cert.public_key = key
    cert.not_before = 1.hour.ago
    cert.not_after = 1.hour.from_now
    extensions = OpenSSL::X509::ExtensionFactory.new(cert, cert)
    cert.add_extension(extensions.create_extension('subjectAltName', 'DNS:shop.example,DNS:localhost,IP:127.0.0.1'))
    cert.add_extension(extensions.create_extension('basicConstraints', 'CA:TRUE', true))
    cert.sign(key, OpenSSL::Digest.new('SHA256'))
    cert
  end

  let(:handler) { ->(socket, _request) { respond(socket, 200, 'hello') } }
  let(:requests) { Queue.new }
  let!(:server) do
    context = OpenSSL::SSL::SSLContext.new
    context.cert = certificate
    context.key = key
    OpenSSL::SSL::SSLServer.new(TCPServer.new('127.0.0.1', 0), context)
  end
  let(:port) { server.to_io.addr[1] }
  let(:resolved) { { 'shop.example' => [public_ip], 'internal.example' => ['10.0.0.5'] } }

  before do
    server_thread = Thread.new do
      loop do
        socket = server.accept
        request = read_request(socket)
        requests << request
        handler.call(socket, request)
      rescue OpenSSL::SSL::SSLError, IOError, SystemCallError
        next
      ensure
        socket&.close
      end
    end
    @server_thread = server_thread

    store = OpenSSL::X509::Store.new
    store.add_cert(certificate)
    stub_const('OpenSSL::SSL::SSLContext::DEFAULT_CERT_STORE', store)

    allow(described_class).to receive(:resolve).and_wrap_original do |original, hostname|
      resolved.key?(hostname) ? resolved[hostname].map { |address| IPAddr.new(address) } : original.call(hostname)
    end

    allow(TCPSocket).to receive(:open).and_wrap_original do |original, address, target_port, *rest, **options|
      address == public_ip ? original.call('127.0.0.1', target_port, *rest, **options) : original.call(address, target_port, *rest, **options)
    end

    described_class.timeout = 2
  end

  after do
    described_class.timeout = nil
    @server_thread.kill
    server.close
  end

  def read_request(socket)
    head = +''
    head << socket.readpartial(4096) until head.include?("\r\n\r\n")
    head, body = head.split("\r\n\r\n", 2)
    length = head[/content-length: (\d+)/i, 1].to_i
    body << socket.readpartial(4096) while body.bytesize < length
    { head: head, body: body }
  end

  def respond(socket, status, body, headers = {})
    head = headers.merge('Content-Length' => body.bytesize, 'Connection' => 'close').map { |name, value| "#{name}: #{value}\r\n" }.join
    socket.write("HTTP/1.1 #{status} Status\r\n#{head}\r\n#{body}")
  end

  def url(path = '/profile', host: 'shop.example')
    "https://#{host}:#{port}#{path}"
  end

  describe '.get' do
    it 'fetches from a public address over https' do
      result = described_class.get(url, max_bytes: 1.kilobyte)

      expect(result).to be_success
      expect(result).to have_attributes(status: 200, body: 'hello', error: nil)
      expect(requests.pop[:head]).to include("Host: shop.example:#{port}")
    end

    it 'returns a server error status without calling it an error' do
      allow(handler).to receive(:call) { |socket, _| respond(socket, 404, 'missing') }

      result = described_class.get(url, max_bytes: 1.kilobyte)

      expect(result).not_to be_success
      expect(result).to have_attributes(status: 404, body: 'missing', error: nil)
    end

    it 'refuses http' do
      result = described_class.get("http://shop.example:#{port}/", max_bytes: 1.kilobyte)

      expect(result).to have_attributes(error: :scheme_not_allowed, status: nil)
      expect(requests).to be_empty
    end

    it 'refuses an address that is not a URL, or that carries credentials' do
      expect(described_class.get('not a url', max_bytes: 1).error).to eq(:invalid_url)
      expect(described_class.get('ftp://shop.example/', max_bytes: 1).error).to eq(:invalid_url)
      expect(described_class.get("https://user:secret@shop.example:#{port}/", max_bytes: 1).error).to eq(:invalid_url)
    end

    it 'refuses a private address' do
      expect(described_class.get('https://10.0.0.5/', max_bytes: 1).error).to eq(:private_address)
      expect(described_class.get('https://192.168.1.1/', max_bytes: 1).error).to eq(:private_address)
      expect(described_class.get('https://169.254.169.254/latest/meta-data', max_bytes: 1).error).to eq(:private_address)
    end

    it 'refuses a loopback address' do
      expect(described_class.get(url(host: '127.0.0.1'), max_bytes: 1).error).to eq(:private_address)
      expect(described_class.get(url(host: '[::1]'), max_bytes: 1).error).to eq(:private_address)
      expect(described_class.get(url(host: 'localhost'), max_bytes: 1).error).to eq(:private_address)
      expect(requests).to be_empty
    end

    it 'refuses a name that resolves to a private address' do
      result = described_class.get(url(host: 'internal.example'), max_bytes: 1.kilobyte)

      expect(result.error).to eq(:private_address)
      expect(TCPSocket).not_to have_received(:open)
    end

    it 'tries only the first addresses of a name' do
      resolved['many.example'] = Array.new(10) { |index| "93.184.216.#{index + 100}" }
      attempts = []
      allow(TCPSocket).to receive(:open) { |address, *| attempts << address and raise Errno::ECONNREFUSED }

      expect(described_class.get(url(host: 'many.example'), max_bytes: 1).error).to eq(:connection_failed)
      expect(attempts.size).to eq(described_class::MAX_ADDRESSES)
    end

    it 'reaches a public address that the name lists after private ones' do
      resolved['shop.example'] = ['100.64.0.1', '100.64.0.2', '10.0.0.5', public_ip]

      expect(described_class.get(url, max_bytes: 1.kilobyte)).to be_success
      expect(TCPSocket).to have_received(:open).with(public_ip, port, any_args)
    end

    it 'connects to the address it checked, not one the name answers later' do
      answers = [[public_ip], ['127.0.0.1']]
      allow(described_class).to receive(:resolve).with('shop.example') { answers.shift.map { |address| IPAddr.new(address) } }

      expect(described_class.get(url, max_bytes: 1.kilobyte)).to be_success
      expect(described_class).to have_received(:resolve).with('shop.example').once
      expect(TCPSocket).to have_received(:open).with(public_ip, port, any_args)
    end

    it 'does not follow a redirect' do
      allow(handler).to receive(:call) { |socket, _| respond(socket, 302, '', 'Location' => "https://127.0.0.1:#{port}/secret") }

      result = described_class.get(url, max_bytes: 1.kilobyte)

      expect(result).to have_attributes(status: 302, error: :redirect, body: nil)
      expect(result).not_to be_success
      expect(requests.size).to eq(1)
    end

    it 'does not follow a redirect to a private address' do
      allow(handler).to receive(:call) { |socket, _| respond(socket, 301, '', 'Location' => 'https://internal.example/') }

      expect(described_class.get(url, max_bytes: 1.kilobyte).error).to eq(:redirect)
      expect(described_class).not_to have_received(:resolve).with('internal.example')
    end

    it 'refuses a body over the size limit' do
      allow(handler).to receive(:call) { |socket, _| respond(socket, 200, 'x' * 2.kilobytes) }

      expect(described_class.get(url, max_bytes: 1.kilobyte)).to have_attributes(error: :too_large, body: nil)
    end

    it 'refuses a body over the size limit that declares no length' do
      allow(handler).to receive(:call) do |socket, _|
        socket.write("HTTP/1.1 200 OK\r\nConnection: close\r\n\r\n")
        20.times { socket.write('x' * 1.kilobyte) }
      end

      expect(described_class.get(url, max_bytes: 4.kilobytes)).to have_attributes(error: :too_large, body: nil)
    end

    it 'does not read the body of a redirect' do
      allow(handler).to receive(:call) do |socket, _|
        socket.write("HTTP/1.1 302 Found\r\nLocation: /next\r\nContent-Length: 100000000\r\n\r\n")
        loop { socket.write('x' * 1.kilobyte) }
      end

      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      expect(described_class.get(url, max_bytes: 1.kilobyte).error).to eq(:redirect)
      expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 1
    end

    it 'gives up on a server that does not answer in time' do
      described_class.timeout = 0.3
      allow(handler).to receive(:call) do |socket, _|
        sleep 1
        respond(socket, 200, 'late')
      end

      expect(described_class.get(url, max_bytes: 1.kilobyte)).to have_attributes(error: :timeout, body: nil)
    end

    it 'gives up on a server that sends its body too slowly' do
      described_class.timeout = 0.5
      allow(handler).to receive(:call) do |socket, _|
        socket.write("HTTP/1.1 200 OK\r\nContent-Length: 100\r\nConnection: close\r\n\r\n")
        10.times do
          socket.write('x')
          socket.flush
          sleep 0.15
        end
      end

      expect(described_class.get(url, max_bytes: 1.kilobyte)).to have_attributes(error: :timeout, body: nil)
    end

    it 'gives up on a server that sends its headers too slowly' do
      described_class.timeout = 0.6
      allow(handler).to receive(:call) do |socket, _|
        socket.write("HTTP/1.1 200 OK\r\nX: ")
        20.times do
          socket.write('a')
          socket.flush
          sleep 0.1
        end
      end

      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      expect(described_class.get(url, max_bytes: 1.kilobyte).error).to eq(:timeout)
      expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 1
    end

    it 'reports a name that does not resolve' do
      resolved['nowhere.example'] = []

      expect(described_class.get('https://nowhere.example/', max_bytes: 1).error).to eq(:unresolved_host)
    end

    describe 'cache_for' do
      let(:cache) { ActiveSupport::Cache::MemoryStore.new }

      before { allow(Rails).to receive(:cache).and_return(cache) }

      it 'serves a successful answer from the cache' do
        2.times { expect(described_class.get(url, max_bytes: 1.kilobyte, cache_for: 1.minute).body).to eq('hello') }

        expect(requests.size).to eq(1)
      end

      it 'stops serving an internal answer once the host is no longer allowed' do
        internal_url = url(host: 'localhost')
        allow(Spree::WebhookEndpoint).to receive(:allowed_internal_host?).with(internal_url).and_return(true)
        expect(described_class.get(internal_url, max_bytes: 1.kilobyte, cache_for: 1.minute, allow_internal: true)).to be_success

        allow(Spree::WebhookEndpoint).to receive(:allowed_internal_host?).with(internal_url).and_return(false)

        expect(described_class.get(internal_url, max_bytes: 1.kilobyte, cache_for: 1.minute, allow_internal: true).error).
          to eq(:private_address)
      end

      it 'checks the allowance once per call' do
        internal_url = url(host: 'localhost')
        allow(Spree::WebhookEndpoint).to receive(:allowed_internal_host?).with(internal_url).and_return(false, true)

        expect(described_class.get(internal_url, max_bytes: 1.kilobyte, cache_for: 1.minute, allow_internal: true).error).
          to eq(:private_address)
        expect(Spree::WebhookEndpoint).to have_received(:allowed_internal_host?).once
      end

      it 'does not cache a failure' do
        allow(handler).to receive(:call) { |socket, _| respond(socket, 500, 'down') }

        2.times { described_class.get(url, max_bytes: 1.kilobyte, cache_for: 1.minute) }

        expect(requests.size).to eq(2)
      end
    end

    describe 'allow_internal' do
      let(:internal_url) { url(host: 'localhost') }

      it 'reaches a host the installation allows' do
        allow(Spree::WebhookEndpoint).to receive(:allowed_internal_host?).with(internal_url).and_return(true)

        expect(described_class.get(internal_url, max_bytes: 1.kilobyte, allow_internal: true).body).to eq('hello')
      end

      it 'reaches any address in development' do
        allow(Rails.env).to receive(:development?).and_return(true)

        expect(described_class.get(internal_url, max_bytes: 1.kilobyte, allow_internal: true).body).to eq('hello')
      end

      it 'reaches plain http in development' do
        allow(Rails.env).to receive(:development?).and_return(true)
        plain = TCPServer.new('127.0.0.1', 0)
        thread = Thread.new do
          socket = plain.accept
          read_request(socket)
          respond(socket, 200, 'local')
          socket.close
        end

        result = described_class.get("http://localhost:#{plain.addr[1]}/", max_bytes: 1.kilobyte, allow_internal: true)

        expect(result.body).to eq('local')
      ensure
        thread&.kill
        plain&.close
      end

      it 'refuses plain http to an allowed host outside development' do
        allow(Spree::WebhookEndpoint).to receive(:allowed_internal_host?).and_return(true)

        expect(described_class.get("http://localhost:#{port}/", max_bytes: 1.kilobyte, allow_internal: true).error).to eq(:scheme_not_allowed)
      end

      it 'keeps the other limits' do
        allow(Spree::WebhookEndpoint).to receive(:allowed_internal_host?).and_return(true)
        allow(handler).to receive(:call) { |socket, _| respond(socket, 302, '', 'Location' => '/elsewhere') }

        expect(described_class.get(internal_url, max_bytes: 1.kilobyte, allow_internal: true).error).to eq(:redirect)
      end

      it 'refuses a host the installation does not allow' do
        expect(described_class.get(internal_url, max_bytes: 1.kilobyte, allow_internal: true).error).to eq(:private_address)
      end

      it 'gives no allowance without it' do
        allow(Spree::WebhookEndpoint).to receive(:allowed_internal_host?).and_return(true)

        expect(described_class.get(internal_url, max_bytes: 1.kilobyte).error).to eq(:private_address)
        expect(requests).to be_empty
      end
    end
  end

  describe '.post' do
    it 'posts the body and headers to a public address' do
      allow(handler).to receive(:call) { |socket, request| respond(socket, 202, "got #{request[:body]}") }

      result = described_class.post(url('/webhooks'), body: '{"id":1}', headers: { 'Content-Type' => 'application/json' })

      expect(result).to have_attributes(status: 202, body: 'got {"id":1}', error: nil)
      expect(requests.pop[:head]).to start_with('POST /webhooks').and include('Content-Type: application/json')
    end

    it 'keeps only the start of a long answer' do
      allow(handler).to receive(:call) { |socket, _| respond(socket, 200, 'x' * (described_class::POST_RESPONSE_LIMIT + 10)) }

      result = described_class.post(url, body: '{}')

      expect(result).to be_success
      expect(result.body.bytesize).to eq(described_class::POST_RESPONSE_LIMIT)
    end

    it 'refuses an answer longer than max_bytes instead of cutting it' do
      allow(handler).to receive(:call) { |socket, _| respond(socket, 200, 'x' * 11) }

      expect(described_class.post(url, body: '{}', max_bytes: 10)).to have_attributes(error: :too_large, body: nil)
    end

    it 'reaches a host the installation allows only with allow_internal' do
      internal_url = url(host: 'localhost')
      allow(Spree::WebhookEndpoint).to receive(:allowed_internal_host?).with(internal_url).and_return(true)

      expect(described_class.post(internal_url, body: '{}', allow_internal: true)).to be_success
      expect(described_class.post(internal_url, body: '{}').error).to eq(:private_address)
    end

    it 'stops reading an endless answer at the limit' do
      allow(handler).to receive(:call) do |socket, _|
        socket.write("HTTP/1.1 200 OK\r\nConnection: close\r\n\r\n")
        loop { socket.write('x' * 1.kilobyte) }
      end

      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      result = described_class.post(url, body: '{}')

      expect(result).to be_success
      expect(result.body.bytesize).to eq(described_class::POST_RESPONSE_LIMIT)
      expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 1
    end

    it 'stops as soon as the answer fills the limit' do
      described_class.timeout = 0.5
      allow(handler).to receive(:call) do |socket, _|
        socket.write("HTTP/1.1 200 OK\r\nConnection: close\r\n\r\n#{'x' * described_class::POST_RESPONSE_LIMIT}")
        sleep 2
      end

      result = described_class.post(url, body: '{}')

      expect(result).to be_success
      expect(result.body.bytesize).to eq(described_class::POST_RESPONSE_LIMIT)
    end

    it 'does not post again to another address when the answer breaks off' do
      resolved['shop.example'] = [public_ip, '93.184.216.35']
      allow(TCPSocket).to receive(:open).and_wrap_original do |original, _address, target_port, *rest, **options|
        original.call('127.0.0.1', target_port, *rest, **options)
      end
      # A timeout SsrfFilter would retry on the next address, raised after the answer began.
      allow(described_class).to receive(:read_within).and_raise(Errno::ETIMEDOUT)

      expect(described_class.post(url, body: '{}').error).to eq(:connection_failed)
      expect(requests.size).to eq(1)
    end

    it 'refuses a private address' do
      expect(described_class.post(url(host: 'internal.example'), body: '{}').error).to eq(:private_address)
      expect(requests).to be_empty
    end

    it 'refuses http' do
      expect(described_class.post("http://shop.example:#{port}/", body: '{}').error).to eq(:scheme_not_allowed)
    end

    it 'does not follow a redirect' do
      allow(handler).to receive(:call) { |socket, _| respond(socket, 307, '', 'Location' => '/again') }

      expect(described_class.post(url, body: '{}').error).to eq(:redirect)
      expect(requests.size).to eq(1)
    end
  end
end
