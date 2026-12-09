# frozen_string_literal: true

module Spree
  # Encrypts a credential handed to a background job, such as a password reset
  # token or the secrets withheld from a webhook payload.
  #
  # Queue backends store job arguments as readable JSON: Solid Queue keeps them
  # in `solid_queue_jobs.arguments`, finished jobs included, and Active Job logs
  # them when a job is enqueued. A credential passed as a plain argument can
  # then be read and used by anyone with access to the database or the logs.
  #
  # {.encrypt} turns the credential into an envelope, a plain hash encrypted
  # with a key derived from the application's `secret_key_base`. The job keeps
  # the envelope as its argument, so a retry stays encrypted too, and opens it
  # with {.decrypt} when it runs.
  #
  # An envelope that cannot be opened (`secret_key_base` was rotated while the
  # job waited) decrypts to nil, so the job runs without the credential rather
  # than being dropped.
  #
  # @example
  #   SomeJob.perform_later(user.id, Spree::JobSecret.encrypt(token))
  #
  #   def perform(user_id, token)
  #     token = Spree::JobSecret.decrypt(token)
  #   end
  module JobSecret
    ENVELOPE_KEY = 'spree_job_secret'
    KEY_SALT = 'spree/job_secret'
    PURPOSE = 'spree.job_secret'

    class << self
      # @param value [String, Hash, nil] a JSON-compatible credential
      # @return [Hash, nil] the encrypted envelope, or nil when there is
      #   nothing to encrypt
      def encrypt(value)
        return if value.blank?
        return value if envelope?(value)

        { ENVELOPE_KEY => encryptor.encrypt_and_sign(value, purpose: PURPOSE) }
      end

      # @param value [Hash, Object] an envelope from {.encrypt}
      # @return [Object, nil] the credential; a value that is not an envelope
      #   as it was, so jobs enqueued before it was encrypted keep working
      def decrypt(value)
        return value unless envelope?(value)

        encryptor.decrypt_and_verify(value[ENVELOPE_KEY] || value[ENVELOPE_KEY.to_sym], purpose: PURPOSE)
      rescue ActiveSupport::MessageEncryptor::InvalidMessage => e
        Rails.error.report(e, handled: true, source: 'spree.job_secret')
        nil
      end

      # @return [Boolean] whether +value+ is an envelope from {.encrypt}
      def envelope?(value)
        value.is_a?(Hash) && value.size == 1 && value.keys.first.to_s == ENVELOPE_KEY
      end

      private

      def encryptor
        @encryptor ||= ActiveSupport::MessageEncryptor.new(
          Rails.application.key_generator.generate_key(KEY_SALT, ActiveSupport::MessageEncryptor.key_len),
          serializer: :json
        )
      end
    end
  end
end
