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
        pem = preferred_signing_private_key
        # Kept per key, not per record: a reload brings back what was stored.
        @signing_key = nil unless @signing_key_pem == pem
        @signing_key_pem = pem
        @signing_key ||= OpenSSL::PKey::EC.new(pem)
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

      # Two requests may ask at once; the row lock makes the second use the
      # first one's key. A copy of the row is written, so unsaved changes to
      # this store are neither saved nor lost.
      # The first call is often a read, such as the profile, so it runs on the
      # writing role. Inside a caller's transaction the key is only kept if
      # that transaction commits.
      def create_signing_key
        previous = secret_preferences
        edited = secret_preferences_changed?
        ActiveRecord::Base.connected_to(role: :writing) do
          self.class.transaction do
            locked = self.class.unscoped.lock.find(id)
            refuse_unreadable_signing_key(locked)
            if locked.preferred_signing_private_key.blank?
              warn_unencrypted_signing_key
              locked.preferred_signing_private_key = OpenSSL::PKey::EC.generate(CURVE).to_pem
              locked.update_columns(secret_preferences: locked.secret_preferences)
            end
            if edited
              self.preferred_signing_private_key = locked.preferred_signing_private_key
            else
              self.secret_preferences = locked.secret_preferences
              clear_attribute_changes([:secret_preferences])
            end
            self.class.current_transaction.after_rollback do
              self.secret_preferences = previous
              clear_attribute_changes([:secret_preferences]) unless edited
            end
          end
        end
      end

      # A process without encryption keys reads an encrypted column as an
      # empty one, and would replace a key that agents already trust.
      def refuse_unreadable_signing_key(locked)
        stored = locked.secret_preferences_before_type_cast
        return if secret_preferences_encrypted? || stored.blank?
        return unless ActiveRecord::Encryption.encryptor.encrypted?(stored)

        raise ActiveRecord::Encryption::Errors::Configuration,
              'The store signing key is encrypted, but Active Record encryption is not configured in this process.'
      end

      # Secrets are stored in plain text until Active Record encryption is
      # configured, as payment method and integration secrets are. A signing
      # key copied in that time stays valid, so the operator is told.
      def warn_unencrypted_signing_key
        return if secret_preferences_encrypted?

        Rails.logger.warn('[Spree] Creating the store signing key without Active Record encryption configured: ' \
                          'it is stored in plain text until you configure encryption and run ' \
                          'spree:upgrade:encrypt_secret_preferences.')
      end

      def secret_preferences_encrypted?
        self.class.encrypted_attributes.to_a.include?(:secret_preferences)
      end
    end
  end
end
