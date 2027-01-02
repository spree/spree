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

      # The public key for the Store API's store record, or nil for a store
      # that cannot sign: without Active Record encryption it has no key, and
      # with the wrong encryption keys it cannot read the one it has. Nor can
      # it make its first key while the database takes no writes.
      #
      # @return [Hash, nil] see {#signing_jwk}
      def published_signing_jwk
        signing_jwk
      rescue ActiveRecord::Encryption::Errors::Configuration
        nil
      rescue ActiveRecord::Encryption::Errors::Base, ActiveRecord::ActiveRecordError, OpenSSL::PKey::PKeyError, JSON::ParserError => e
        # Only the kind of error: a parser's message can quote the secret. The
        # reporter raises an error that has no backtrace, which would make the
        # original one its cause.
        error = RuntimeError.new("The store's signing key cannot be read or created (#{e.class.name})")
        error.set_backtrace(caller)
        Rails.error.report(error, source: 'spree.stores')
        nil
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
            raise ActiveRecord::Encryption::Errors::Decryption if secrets_unreadable?(stored)

            if stored.preferred_signing_private_key.blank?
              stored.preferred_signing_private_key = OpenSSL::PKey::EC.generate(CURVE).to_pem
              stored.update_columns(secret_preferences: stored.secret_preferences)
            end
            stored.preferred_signing_private_key
          end
        end
      end

      # With the wrong encryption keys the column reads as its own ciphertext,
      # which looks like a store with no key yet: a new one would replace the
      # key the store already has.
      def secrets_unreadable?(stored)
        return false unless stored.encrypted_attribute?(:secret_preferences)

        stored.secret_preferences == ActiveSupport::JSON.decode(stored.read_attribute_before_type_cast(:secret_preferences))
      end
    end
  end
end
