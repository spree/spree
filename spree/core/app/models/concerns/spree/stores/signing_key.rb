module Spree
  module Stores
    # The ES256 key pair a store signs its requests to AI agents with, as the
    # Universal Commerce Protocol asks. It is created the first time it is
    # needed and kept. The private key is a secret preference and never leaves
    # the server; the public key is published as a JWK in the store's profile.
    module SigningKey
      extend ActiveSupport::Concern

      CURVE = 'prime256v1'.freeze

      included do
        include Spree::SecretPreferences

        preference :signing_private_key, :password, internal: true
      end

      # @return [OpenSSL::PKey::EC] the private key
      def signing_key
        create_signing_key if preferred_signing_private_key.blank?
        OpenSSL::PKey::EC.new(preferred_signing_private_key)
      end

      # @return [Hash] the public key, with its RFC 7638 thumbprint as `kid`
      def signing_jwk
        jwk = JWT::JWK.new(signing_key)
        jwk.export.except(:kid).merge(kid: JWT::JWK::Thumbprint.new(jwk).to_s, use: 'sig', alg: 'ES256')
      end

      # Signs a request to an agent with this store's key (RFC 9421).
      #
      # @return [Hash{String => String}] the headers to send it with
      def sign_request(method:, url:, headers: {}, body: nil)
        Spree::HttpSignatures.sign(method: method, url: url, headers: headers, body: body, key: signing_key, keyid: signing_jwk[:kid])
      end

      private

      # Two requests may ask at once; the row lock makes the second use the
      # first one's key. A copy of the row is written, so unsaved changes to
      # this store are neither saved nor lost.
      def create_signing_key
        self.class.transaction do
          locked = self.class.unscoped.lock.find(id)
          if locked.preferred_signing_private_key.blank?
            locked.preferred_signing_private_key = OpenSSL::PKey::EC.generate(CURVE).to_pem
            locked.update_columns(secret_preferences: locked.secret_preferences)
          end
          self.secret_preferences = locked.secret_preferences
          clear_attribute_changes([:secret_preferences])
        end
      end
    end
  end
end
