require 'spec_helper'

RSpec.describe Spree::Stores::SigningKey do
  use_record_fixtures

  let(:store) { spree_stores(:other) }

  describe '#signing_key' do
    it 'creates a P-256 key pair once and keeps it' do
      key = store.signing_key

      expect(key.group.curve_name).to eq('prime256v1')
      expect(key).to be_private
      expect(Spree::Store.find(store.id).signing_key.to_pem).to eq(key.to_pem)
    end

    it 'keeps the private key out of the plain preferences' do
      store.signing_key
      store.reload

      expect(store.preferences.to_h).not_to have_key('signing_private_key')
      expect(store.secret_preferences['signing_private_key']).to include('PRIVATE KEY')
    end

    it 'refuses to create a key without Active Record encryption' do
      store
      allow(Spree::Store).to receive(:encrypted_attributes).and_return([])

      expect { store.signing_key }.to raise_error(ActiveRecord::Encryption::Errors::Configuration)
      expect(store.reload.preferred_signing_private_key).to be_blank
    end

    it 'keeps the key out of inspect output without encryption keys' do
      allow(ActiveRecord::Encryption.config).to receive(:has_primary_key?).and_return(false)
      unencrypted = Class.new(ActiveRecord::Base) do
        self.table_name = 'spree_stores'
        def self.name = 'UnencryptedStore'
        include Spree::SecretPreferences
      end
      record = unencrypted.new(secret_preferences: { signing_private_key: 'BEGIN EC PRIVATE KEY' })

      expect(record.inspect).not_to include('BEGIN EC PRIVATE KEY')
    end

    it 'keeps unsaved secret edits when it creates the key' do
      store.secret_preferences = { 'other_secret' => 'unsaved' }
      store.signing_key
      store.save!

      expect(store.reload.secret_preferences).to include('other_secret' => 'unsaved')
      expect(store.preferred_signing_private_key).to be_present
    end

    it 'leaves unsaved changes to the store alone' do
      store.name = 'Unsaved name'
      store.signing_key

      expect(store.name).to eq('Unsaved name')
      expect(store).to be_changed
      expect(store.reload.name).not_to eq('Unsaved name')
    end

    it 'uses the key another request created first' do
      other = Spree::Store.find(store.id)
      first = other.signing_key

      expect(store.signing_key.to_pem).to eq(first.to_pem)
    end
  end

  describe '#signing_jwk' do
    it 'is the public key as a JWK, with its RFC 7638 thumbprint as kid' do
      jwk = store.signing_jwk

      expect(jwk).to include(kty: 'EC', crv: 'P-256', use: 'sig', alg: 'ES256')
      expect(jwk.keys).to contain_exactly(:kty, :crv, :x, :y, :kid, :use, :alg)
      expect(jwk[:kid]).to eq(JWT::JWK::Thumbprint.new(JWT::JWK.new(store.signing_key)).to_s)
    end
  end

  describe '#sign_request' do
    it 'signs a request that verifies against the published key' do
      jwk = store.signing_jwk
      headers = store.sign_request(method: 'POST', url: 'https://agent.example/webhooks/orders',
                                   headers: { 'Content-Type' => 'application/json' }, body: '{"id":"or_1"}')
      signature_params = headers['Signature-Input'].delete_prefix('sig1=')
      base = <<~BASE.chomp
        "@method": POST
        "@authority": agent.example
        "@path": /webhooks/orders
        "content-digest": #{headers['Content-Digest']}
        "content-type": application/json
        "@signature-params": #{signature_params}
      BASE
      signature = Base64.strict_decode64(headers['Signature'][/\Asig1=:(.+):\z/, 1])
      public_key = JWT::JWK.import(jwk.slice(:kty, :crv, :x, :y)).verify_key

      expect(signature_params).to end_with(%(;keyid="#{jwk[:kid]}"))
      expect(JWT::JWA.resolve('ES256').verify(data: base, signature: signature, verification_key: public_key)).to be(true)
    end
  end
end
