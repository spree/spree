require 'spec_helper'

RSpec.describe Spree::HttpSignatures do
  let(:key) { OpenSSL::PKey::EC.generate('prime256v1') }
  let(:jwk) { JWT::JWK.new(key).export.merge(kid: 'agent-2026', use: 'sig', alg: 'ES256').stringify_keys }
  let(:url) { 'https://shop.example/api/v3/store/mcp' }
  let(:body) { '{"jsonrpc":"2.0","id":1,"method":"tools/call"}' }
  let(:headers) do
    {
      'Content-Type' => 'application/json',
      'UCP-Agent' => 'profile="https://agent.example/.well-known/ucp"',
      'Idempotency-Key' => '550e8400-e29b-41d4-a716-446655440000'
    }
  end
  let(:created) { Time.zone.at(Time.current.to_i) }

  let(:signed) { described_class.sign(method: 'POST', url: url, headers: headers, body: body, key: key, keyid: 'agent-2026', created: created) }

  def verify(**overrides)
    described_class.verify(method: 'POST', url: url, headers: signed, body: body, keys: [jwk], **overrides)
  end

  describe '.sign' do
    it 'adds a sha-256 Content-Digest of the body' do
      expect(signed['Content-Digest']).to eq("sha-256=:#{Base64.strict_encode64(Digest::SHA256.digest(body))}:")
    end

    it 'covers the request, the agent, the idempotency key and the body' do
      expect(signed['Signature-Input']).to eq(
        'sig1=("@method" "@authority" "@path" "ucp-agent" "idempotency-key" "content-digest" "content-type")' \
        ";created=#{created.to_i};keyid=\"agent-2026\""
      )
    end

    it 'signs the RFC 9421 signature base with a raw r||s ECDSA signature' do
      base = <<~BASE.chomp
        "@method": POST
        "@authority": shop.example
        "@path": /api/v3/store/mcp
        "ucp-agent": profile="https://agent.example/.well-known/ucp"
        "idempotency-key": 550e8400-e29b-41d4-a716-446655440000
        "content-digest": #{signed['Content-Digest']}
        "content-type": application/json
        "@signature-params": #{signed['Signature-Input'].delete_prefix('sig1=')}
      BASE
      raw = Base64.strict_decode64(signed['Signature'][/\Asig1=:(.+):\z/, 1])
      der = OpenSSL::ASN1::Sequence.new([raw.byteslice(0, 32), raw.byteslice(32, 32)].map do |half|
        OpenSSL::ASN1::Integer.new(OpenSSL::BN.new(half, 2))
      end).to_der

      expect(raw.bytesize).to eq(64)
      expect(key.verify(OpenSSL::Digest.new('SHA256'), der, base)).to be(true)
    end

    it 'covers only the request line without a body or UCP headers' do
      signed = described_class.sign(method: 'get', url: 'https://shop.example:8443/ucp?x=1', headers: {}, key: key, keyid: 'k', created: created)

      expect(signed).not_to have_key('Content-Digest')
      expect(signed['Signature-Input']).to start_with('sig1=("@method" "@authority" "@path" "@query");')
      expect(described_class.verify(method: 'GET', url: 'https://shop.example:8443/ucp?x=1', headers: signed, body: nil,
                                    keys: [jwk.merge('kid' => 'k')])).to be_verified
    end
  end

  it 'signs a body sent without a Content-Type' do
    signed = described_class.sign(method: 'POST', url: url, headers: {}, body: body, key: key, keyid: 'agent-2026')

    expect(signed['Signature-Input']).to include('"content-digest")')
    expect(verify(headers: signed)).to be_verified
  end

  describe '.verify' do
    it 'verifies a request signed with a key in the set' do
      result = verify(keys: [jwk.merge('kid' => 'other'), jwk])

      expect(result).to be_verified
      expect(result.keyid).to eq('agent-2026')
    end

    it 'reads the headers of a Rails request' do
      env = signed.to_h { |name, value| [name == 'Content-Type' ? 'CONTENT_TYPE' : "HTTP_#{name.upcase.tr('-', '_')}", value] }

      expect(verify(headers: ActionDispatch::Http::Headers.from_hash(env))).to be_verified
    end

    it 'checks a forwarded request against the address the agent called' do
      storefront_url = 'https://shop.example/mcp'
      agent_signed = described_class.sign(method: 'POST', url: storefront_url, headers: headers, body: body, key: key, keyid: 'agent-2026')
      env = agent_signed.to_h { |name, value| [name == 'Content-Type' ? 'CONTENT_TYPE' : "HTTP_#{name.upcase.tr('-', '_')}", value] }
      forwarded = ActionDispatch::Http::Headers.from_hash(env.merge('HTTP_HOST' => 'api.shop.example'))

      expect(verify(url: storefront_url, headers: forwarded)).to be_verified
      expect(verify(url: 'https://api.shop.example/api/v3/store/mcp', headers: forwarded).error).to eq(:signature_invalid)
    end

    it 'refuses an unsigned request' do
      expect(verify(headers: headers).error).to eq(:signature_missing)
    end

    it 'refuses a changed body' do
      expect(verify(body: body.sub('1', '2')).error).to eq(:digest_mismatch)
    end

    it 'refuses a changed path, method or host' do
      expect(verify(url: 'https://shop.example/api/v3/store/other').error).to eq(:signature_invalid)
      expect(verify(method: 'PUT').error).to eq(:signature_invalid)
      expect(verify(url: 'https://evil.example/api/v3/store/mcp').error).to eq(:signature_invalid)
    end

    it 'refuses a changed covered header' do
      expect(verify(headers: signed.merge('UCP-Agent' => 'profile="https://evil.example/.well-known/ucp"')).error).to eq(:signature_invalid)
    end

    it 'refuses a signature that leaves out a header the request carries' do
      unsigned_agent = described_class.sign(method: 'POST', url: url, headers: headers.except('UCP-Agent'), body: body, key: key, keyid: 'agent-2026')

      expect(verify(headers: unsigned_agent.merge('UCP-Agent' => headers['UCP-Agent'])).error).to eq(:signature_invalid)
    end

    it 'refuses a signature that leaves out the media type of the body it carries' do
      untyped = described_class.sign(method: 'POST', url: url, headers: headers.except('Content-Type'), body: body, key: key, keyid: 'agent-2026')

      expect(verify(headers: untyped.merge('Content-Type' => 'text/plain')).error).to eq(:signature_invalid)
    end

    it 'refuses a signature made with another key' do
      other = OpenSSL::PKey::EC.generate('prime256v1')
      forged = described_class.sign(method: 'POST', url: url, headers: headers, body: body, key: other, keyid: 'agent-2026')

      expect(verify(headers: forged).error).to eq(:signature_invalid)
    end

    it 'refuses a key id the profile does not list' do
      expect(verify(keys: [jwk.merge('kid' => 'other')]).error).to eq(:key_not_found)
    end

    it 'skips a key meant for encryption' do
      expect(verify(keys: [jwk.merge('use' => 'enc')]).error).to eq(:key_not_found)
    end

    it 'refuses a key of an unsupported type' do
      expect(verify(keys: [{ 'kid' => 'agent-2026', 'kty' => 'OKP', 'crv' => 'Ed25519', 'x' => 'abc' }]).error).to eq(:algorithm_unsupported)
    end

    it 'refuses an expired signature, an old one, or one from the future' do
      expired = signed.merge('Signature-Input' => signed['Signature-Input'] + ";expires=#{1.minute.ago.to_i}")
      old = described_class.sign(method: 'POST', url: url, headers: headers, body: body, key: key, keyid: 'agent-2026', created: 10.minutes.ago)
      future = described_class.sign(method: 'POST', url: url, headers: headers, body: body, key: key, keyid: 'agent-2026', created: 1.hour.from_now)

      expect(verify(headers: expired).error).to eq(:signature_invalid)
      expect(verify(headers: old).error).to eq(:signature_invalid)
      expect(verify(headers: future).error).to eq(:signature_invalid)
    end

    it 'refuses a malformed key in the signer\'s profile without raising' do
      expect(verify(keys: [jwk.merge('x' => '!!', 'y' => '!!')]).error).to eq(:signature_invalid)
      expect(verify(keys: [jwk.merge('x' => 1)]).error).to eq(:signature_invalid)
    end

    it 'accepts a signature sent without base64 padding' do
      expect(verify(headers: signed.merge('Signature' => signed['Signature'].sub(/=+:\z/, ':')))).to be_verified
    end

    it 'checks the sha-256 entry of a Content-Digest that lists several algorithms' do
      sha512 = "sha-512=:#{Base64.strict_encode64(Digest::SHA512.digest(body))}:"
      allow(described_class).to receive(:content_digest).and_return("#{sha512}, #{described_class.content_digest(body)}")
      multiple = described_class.sign(method: 'POST', url: url, headers: headers, body: body, key: key, keyid: 'agent-2026')

      expect(multiple['Content-Digest']).to start_with('sha-512=')
      expect(verify(headers: multiple)).to be_verified
      expect(verify(headers: multiple, body: "#{body} ")).to have_attributes(error: :digest_mismatch)
    end

    it 'refuses a header that is not valid UTF-8 without raising' do
      expect(verify(headers: signed.merge('Signature-Input' => "sig1=(\"@method\");keyid=\"\xff\"")).error).to eq(:signature_invalid)
    end

    it 'refuses a covered component that is not a string' do
      input = signed['Signature-Input'].sub('"content-type")', '"content-type" 5)')

      expect(verify(headers: signed.merge('Signature-Input' => input)).error).to eq(:signature_invalid)
    end

    it 'refuses a declared algorithm that does not match the key' do
      matching = described_class.sign(method: 'POST', url: url, headers: headers, body: body, key: key, keyid: 'agent-2026')
      mismatched = signed.merge('Signature-Input' => "#{signed['Signature-Input']};alg=\"rsa-pss-sha512\"")

      expect(verify(headers: mismatched).error).to eq(:algorithm_unsupported)
      expect(verify(headers: matching)).to be_verified
    end

    it 'refuses a malformed header without raising' do
      expect(verify(headers: signed.merge('Signature-Input' => 'sig1=("@method"')).error).to eq(:signature_invalid)
      expect(verify(headers: signed.merge('Signature' => 'sig1=:not base64:')).error).to eq(:signature_invalid)
      expect(verify(headers: signed.merge('Signature' => 'sig1=:AAAA:')).error).to eq(:signature_invalid)
    end

    it 'passes when one of several signatures verifies' do
      extra = signed.merge(
        'Signature-Input' => "#{signed['Signature-Input']}, sig2=(\"@method\");keyid=\"unknown\"",
        'Signature' => "#{signed['Signature']}, sig2=:AAAA:"
      )

      expect(verify(headers: extra)).to be_verified
    end
  end
end
