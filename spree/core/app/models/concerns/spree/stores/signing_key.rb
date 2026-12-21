module Spree
  module Stores
    # The ES256 key pair a store signs its requests to AI agents with, as the
    # Universal Commerce Protocol asks. It is created the first time it is
    # needed and kept, and only with Active Record encryption configured. The
    # private key is an encrypted secret preference and never leaves the
    # server; the public key is published as a JWK in the store's profile.
    module SigningKey
      extend ActiveSupport::Concern

      CURVE = 'prime256v1'.freeze

      included do
        include Spree::SecretPreferences

        preference :signing_private_key, :password, internal: true
      end

      # @return [OpenSSL::PKey::EC] the private key
      def signing_key
        self.preferred_signing_private_key = create_signing_key if preferred_signing_private_key.blank?
        OpenSSL::PKey::EC.new(preferred_signing_private_key)
      end

      # @return [Hash] the public key, with its RFC 7638 thumbprint as `kid`
      def signing_jwk
        JWT::JWK.new(signing_key, kid_generator: JWT::JWK::Thumbprint).export.merge(use: 'sig', alg: 'ES256')
      end

      # Signs a request to an agent with this store's key (RFC 9421).
      #
      # @return [Hash{String => String}] the headers to send it with
      def sign_request(method:, url:, headers: {}, body: nil)
        jwk = signing_jwk
        Spree::HttpSignatures.sign(method: method, url: url, headers: headers, body: body, key: signing_key, keyid: jwk[:kid])
      end

      private

      # Locks the row so two first uses agree on one key. Runs on the writing
      # role, since the first use is often a read.
      def create_signing_key
        unless self.class.encrypted_attributes.to_a.include?(:secret_preferences)
          raise ActiveRecord::Encryption::Errors::Configuration,
                'Configure Active Record encryption before a store can sign: its signing key is a secret.'
        end

        ActiveRecord::Base.connected_to(role: :writing) do
          self.class.transaction do
            stored = self.class.unscoped.lock.find(id)
            if stored.preferred_signing_private_key.blank?
              stored.preferred_signing_private_key = OpenSSL::PKey::EC.generate(CURVE).to_pem
              stored.update_columns(secret_preferences: stored.secret_preferences)
            end
            stored.preferred_signing_private_key
          end
        end
      end
    end
  end
end
