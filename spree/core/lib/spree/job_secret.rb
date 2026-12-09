# frozen_string_literal: true

require 'active_job'

module Spree
  # A credential handed to a background job, such as a password reset token or
  # the secrets withheld from a webhook payload.
  #
  # Queue backends store job arguments as readable JSON: Solid Queue keeps them
  # in `solid_queue_jobs.arguments`, finished jobs included, and Active Job logs
  # them when a job is enqueued. A credential passed as a plain argument can
  # then be read and used by anyone with access to the database or the logs.
  #
  # A credential wrapped in a JobSecret is encrypted with a key derived from the
  # application's `secret_key_base` every time the job is serialized, including
  # when a failed job is enqueued again for a retry. It reads as `[FILTERED]` in
  # logs and error reports. The job unwraps it with {.reveal}.
  #
  # @example
  #   SomeJob.perform_later(user.id, Spree::JobSecret.wrap(token))
  #
  #   def perform(user_id, token)
  #     token = Spree::JobSecret.reveal(token)
  #   end
  class JobSecret
    FILTERED = '[FILTERED]'

    # @param value [Object] a credential, or anything else
    # @return [Spree::JobSecret, Object] the value wrapped, or as it was when
    #   it is blank or already wrapped
    def self.wrap(value)
      value.blank? || value.is_a?(self) ? value : new(value)
    end

    # @param value [Spree::JobSecret, Object]
    # @return [Object] the credential a JobSecret holds, or the value as it
    #   was, so jobs enqueued before a credential was wrapped keep working
    def self.reveal(value)
      value.is_a?(self) ? value.value : value
    end

    # @return [Object] any value Active Job can take as an argument
    attr_reader :value

    def initialize(value)
      @value = value
      freeze
    end

    def ==(other)
      other.is_a?(self.class) && other.value == value
    end
    alias eql? ==

    def hash
      [self.class, value].hash
    end

    def inspect
      "#<#{self.class.name} #{FILTERED}>"
    end

    def to_s
      FILTERED
    end

    # Encrypts a {JobSecret} into the job's arguments and decrypts it back into
    # one, so it is encrypted again if the job is retried.
    class Serializer < ActiveJob::Serializers::ObjectSerializer
      KEY_SALT = 'spree/job_secret'
      PURPOSE = 'spree.job_secret'

      def serialize(secret)
        plain = ActiveJob::Arguments.serialize([secret.value]).first
        super('ciphertext' => encryptor.encrypt_and_sign(plain, purpose: PURPOSE))
      end

      # A ciphertext that does not decrypt (for example after `secret_key_base`
      # was rotated) raises, which Active Job reports as a deserialization error.
      def deserialize(hash)
        plain = encryptor.decrypt_and_verify(hash['ciphertext'], purpose: PURPOSE)
        raise ArgumentError, 'Spree::JobSecret could not be decrypted' if plain.nil?

        JobSecret.new(ActiveJob::Arguments.deserialize([plain]).first)
      end

      def klass
        JobSecret
      end

      private

      def encryptor
        @encryptor ||= begin
          key = Rails.application.key_generator.generate_key(KEY_SALT, ActiveSupport::MessageEncryptor.key_len)
          ActiveSupport::MessageEncryptor.new(key, serializer: :json)
        end
      end
    end
  end
end
