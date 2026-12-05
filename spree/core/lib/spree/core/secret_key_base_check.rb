module Spree
  module Core
    # Refuses to boot a deployed application whose `secret_key_base` is public
    # or guessable. That one value signs admin and customer API tokens, hashes
    # secret API keys and signs Active Storage URLs, so whoever knows it
    # controls the store. Rails already refuses a missing value; an example
    # value copied from a README or a docs page is the case it cannot see.
    module SecretKeyBaseCheck
      class InsecureSecretKeyBase < StandardError; end

      # The shortest secret Rails itself has ever accepted, so no application
      # with a randomly generated secret is refused.
      MINIMUM_LENGTH = 30

      # Example values Spree has published, and the shapes placeholders take.
      PLACEHOLDER = /\A(change[-_ ]?me|replace[-_ ]?me|generate[-_ ]with|your[-_ ]secret|openapi-example-)|\A(.)\2*\z/i

      # Development and test use the secret Rails generates locally, so only
      # a deployed application is checked.
      #
      # @param application [Rails::Application]
      # @raise [InsecureSecretKeyBase]
      # @return [void]
      def self.run!(application)
        verify!(application.secret_key_base) unless Rails.env.local?
      end

      # @param secret [String] the application's secret key base
      # @raise [InsecureSecretKeyBase] when the secret is a placeholder or too short
      # @return [void]
      def self.verify!(secret)
        problem =
          if secret.to_s.match?(PLACEHOLDER)
            'is an example value, not a secret'
          elsif secret.to_s.length < MINIMUM_LENGTH
            "is shorter than #{MINIMUM_LENGTH} characters"
          end
        return unless problem

        raise InsecureSecretKeyBase,
              "SECRET_KEY_BASE #{problem}. Anyone who knows or guesses it can sign admin API tokens for this store. " \
              'Generate a new one with `openssl rand -hex 64`, set it as SECRET_KEY_BASE and start the application again. ' \
              'Secret API keys created under the old value stop working and must be created again.'
      end
    end
  end
end
