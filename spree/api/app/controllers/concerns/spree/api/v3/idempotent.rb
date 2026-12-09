module Spree
  module Api
    module V3
      module Idempotent
        extend ActiveSupport::Concern

        IDEMPOTENCY_TTL = 24.hours
        IDEMPOTENCY_HEADER = 'Idempotency-Key'
        MAX_KEY_LENGTH = 255

        MUTATING_METHODS = %w[POST PUT PATCH DELETE].freeze

        included do
          around_action :check_idempotency, if: :mutating_request?
        end

        class_methods do
          # Registers the replay after the callbacks registered so far, so a
          # cached answer reaches only a caller who still authenticates: a
          # revoked key must not read back what it was once told. Each
          # controller anchor calls this right after its authentication.
          def replay_idempotent_requests_after_authentication
            skip_before_action :replay_idempotent_response, raise: false
            before_action :replay_idempotent_response, if: :mutating_request?
          end
        end

        private

        # Remembers the answer once the request has passed authentication.
        # A request stopped before that, or answered from the cache, leaves
        # the cache as it was.
        def check_idempotency
          key = request.headers[IDEMPOTENCY_HEADER]
          return yield if key.blank?

          if key.length > MAX_KEY_LENGTH
            render_error(
              code: ErrorHandler::ERROR_CODES[:invalid_request],
              message: "Idempotency-Key must be #{MAX_KEY_LENGTH} characters or less.",
              status: :bad_request
            )
            return
          end

          yield

          return unless @idempotency_cache_key && !@idempotent_replayed

          # Cache 2xx and 4xx responses, skip 5xx (transient server errors should be retryable)
          if response.status < 500
            Rails.cache.write(@idempotency_cache_key, {
              body: response.body,
              status: response.status,
              content_type: response.content_type,
              fingerprint: request_fingerprint
            }, expires_in: IDEMPOTENCY_TTL)
          end
        end

        def replay_idempotent_response
          key = request.headers[IDEMPOTENCY_HEADER]
          return if key.blank? || key.length > MAX_KEY_LENGTH || caller_identity.nil?

          @idempotency_cache_key = idempotency_cache_key(key)
          cached = Rails.cache.read(@idempotency_cache_key)
          return unless cached

          @idempotent_replayed = true

          if cached[:fingerprint] != request_fingerprint
            return render_error(
              code: ErrorHandler::ERROR_CODES[:idempotency_key_reused],
              message: I18n.t('spree.idempotency_key_reused'),
              status: :unprocessable_content
            )
          end

          self.response_body = cached[:body]
          self.status = cached[:status]
          response.content_type = cached[:content_type] if cached[:content_type]
          response.headers['Idempotent-Replayed'] = 'true'
        end

        def mutating_request?
          MUTATING_METHODS.include?(request.method)
        end

        def caller_identity
          return @caller_identity if defined?(@caller_identity)

          credentials = []

          credentials << ['secret_key', Spree::ApiKey.compute_token_digest(extract_api_key)] if secret_key_request?

          bearer_token = extract_token
          credentials << ['bearer', Digest::SHA256.hexdigest(bearer_token)] if bearer_token.present?

          credentials << ['order_token', Digest::SHA256.hexdigest(order_token)] if order_token.present?

          @caller_identity = credentials.presence
        end

        def idempotency_cache_key(key)
          # The resolved store partitions the namespace: a staff JWT spans
          # stores, and replaying one store's cached response for a request
          # aimed at another would cross store boundaries. The resolved
          # store — not the raw header — so a header naming the default store
          # and no header at all land in the same partition, as they resolve
          # to the same store.
          digest = Digest::SHA256.hexdigest([*caller_identity.flatten, *idempotency_partition, key].join("\0"))
          "spree:idempotency:#{digest}"
        end

        # What else a cached answer belongs to besides the caller: the store,
        # and on the Seller API the seller acted for.
        def idempotency_partition
          [current_store&.id]
        end

        # Binds replay to the method, path, body and exact query bytes.
        # Separate fixed-length digests prevent query/body delimiter collisions;
        # requests without a query retain their existing cached fingerprint.
        #
        # @return [String] SHA-256 request fingerprint
        def request_fingerprint
          fingerprint = Digest::SHA256.hexdigest("#{request.method}:#{request.path}:#{request.raw_post}")
          return fingerprint if request.query_string.blank?

          query_fingerprint = Digest::SHA256.hexdigest(request.query_string)
          Digest::SHA256.hexdigest("#{fingerprint}:#{query_fingerprint}")
        end
      end
    end
  end
end
