require 'spec_helper'

RSpec.describe Spree::HttpSignatures do
  let(:key) { OpenSSL::PKey::EC.generate('prime256v1') }
  let(:url) { 'https://agent.example/webhooks/orders' }
  let(:body) { '{"id":"ord_1","status":"completed"}' }
  let(:headers) do
    {
      'Content-Type' => 'application/json',
      'UCP-Agent' => 'profile="https://shop.example/.well-known/ucp"',
      'Idempotency-Key' => '550e8400-e29b-41d4-a716-446655440000'
    }
  end
  let(:created) { Time.zone.at(Time.current.to_i) }

  let(:signed) { described_class.sign(method: 'POST', url: url, headers: headers, body: body, key: key, keyid: 'store-key', created: created) }

  # Checks a raw r||s ECDSA signature over a signature base built by hand.
  def signature_valid?(headers, base, signing_key: key, digest: 'SHA256')
    raw = Base64.strict_decode64(headers['Signature'][/\Asig1=:(.+):\z/, 1])
    half = raw.bytesize / 2
    der = OpenSSL::ASN1::Sequence.new([raw.byteslice(0, half), raw.byteslice(half, half)].map do |part|
      OpenSSL::ASN1::Integer.new(OpenSSL::BN.new(part, 2))
    end).to_der

    signing_key.verify(OpenSSL::Digest.new(digest), der, base)
  end

  def params_of(headers)
    headers['Signature-Input'].delete_prefix('sig1=')
  end

  describe '.sign' do
    it 'adds a sha-256 Content-Digest of the body' do
      expect(signed['Content-Digest']).to eq("sha-256=:#{Base64.strict_encode64(Digest::SHA256.digest(body))}:")
    end

    it 'covers the request, the agent, the idempotency key and the body' do
      expect(signed['Signature-Input']).to eq(
        'sig1=("@method" "@authority" "@path" "ucp-agent" "idempotency-key" "content-digest" "content-type")' \
        ";created=#{created.to_i};keyid=\"store-key\""
      )
    end

    it 'signs the RFC 9421 signature base with a raw r||s ECDSA signature' do
      base = <<~BASE.chomp
        "@method": POST
        "@authority": agent.example
        "@path": /webhooks/orders
        "ucp-agent": profile="https://shop.example/.well-known/ucp"
        "idempotency-key": 550e8400-e29b-41d4-a716-446655440000
        "content-digest": #{signed['Content-Digest']}
        "content-type": application/json
        "@signature-params": #{params_of(signed)}
      BASE

      expect(Base64.strict_decode64(signed['Signature'][/\Asig1=:(.+):\z/, 1]).bytesize).to eq(64)
      expect(signature_valid?(signed, base)).to be(true)
    end

    it 'covers only the request line without a body or UCP headers' do
      bare = described_class.sign(method: 'GET', url: 'https://agent.example:8443/ucp?x=1', headers: {}, key: key, keyid: 'k', created: created)
      base = <<~BASE.chomp
        "@method": GET
        "@authority": agent.example:8443
        "@path": /ucp
        "@query": ?x=1
        "@signature-params": #{params_of(bare)}
      BASE

      expect(bare).not_to have_key('Content-Digest')
      expect(params_of(bare)).to start_with('("@method" "@authority" "@path" "@query");')
      expect(signature_valid?(bare, base)).to be(true)
    end

    it 'replaces the digest and signature headers the caller sent, in any case' do
      stale_headers = headers.merge('content-digest' => 'sha-256=:stale:', 'signature' => 'sig1=:AAAA:', 'SIGNATURE-INPUT' => 'sig1=()')
      stale = described_class.sign(method: 'POST', url: url, headers: stale_headers, body: body, key: key, keyid: 'store-key')

      %w[content-digest signature signature-input].each do |name|
        expect(stale.keys.count { |header| header.casecmp?(name) }).to eq(1)
      end
      expect(stale['Content-Digest']).to eq(described_class.content_digest(body))
      expect(stale['Signature-Input']).to start_with('sig1=("@method"')
    end

    it 'signs the method as it is sent' do
      custom = described_class.sign(method: 'purge', url: url, headers: {}, key: key, keyid: 'k', created: created)
      base = <<~BASE.chomp
        "@method": purge
        "@authority": agent.example
        "@path": /webhooks/orders
        "@signature-params": #{params_of(custom)}
      BASE

      expect(signature_valid?(custom, base)).to be(true)
    end

    it 'refuses to sign a body sent without a Content-Type' do
      expect { described_class.sign(method: 'POST', url: url, headers: {}, body: body, key: key, keyid: 'store-key') }.
        to raise_error(ArgumentError, /Content-Type/)
    end

    it 'covers a body of whitespace' do
      spaced = described_class.sign(method: 'POST', url: url, headers: { 'Content-Type' => 'text/plain' }, body: ' ', key: key, keyid: 'k')

      expect(spaced['Content-Digest']).to eq(described_class.content_digest(' '))
      expect(params_of(spaced)).to start_with('("@method" "@authority" "@path" "content-digest" "content-type");')
    end

    it 'signs with a P-384 key' do
      p384 = OpenSSL::PKey::EC.generate('secp384r1')
      bare = described_class.sign(method: 'GET', url: url, headers: {}, key: p384, keyid: 'k')
      base = <<~BASE.chomp
        "@method": GET
        "@authority": agent.example
        "@path": /webhooks/orders
        "@signature-params": #{params_of(bare)}
      BASE

      expect(signature_valid?(bare, base, signing_key: p384, digest: 'SHA384')).to be(true)
    end

    it 'escapes quotes in the key id' do
      quoted = described_class.sign(method: 'GET', url: url, headers: {}, key: key, keyid: 'a"b\\c', created: created)

      expect(params_of(quoted)).to end_with(%(;keyid="a\\"b\\\\c"))
    end

    it 'refuses a key it cannot sign with' do
      expect { described_class.sign(method: 'GET', url: url, headers: {}, key: OpenSSL::PKey::RSA.new(2048), keyid: 'k') }.
        to raise_error(ArgumentError)
    end
  end
end
