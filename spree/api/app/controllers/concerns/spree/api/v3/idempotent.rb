module Spree
  module Api
    module V3
      module Idempotent
        extend ActiveSupport::Concern

        IDEMPOTENCY_TTL = 24.hours
        IDEMPOTENCY_HEADER = 'Idempotency-Key'
        MAX_KEY_LENGTH = 255

        # How long a request may hold its key. A request still running past
        # this loses the claim: a retry may then run, and the late answer is
        # not stored over whatever that retry produced.
        IDEMPOTENCY_LOCK_TTL = 5.minutes
        IN_PROGRESS_RETRY_AFTER = 1

        # Statuses that mean "not now" rather than "no": a retry with the same
        # key must run again instead of reading them back. A 401 asks the user
        # to sign in again, and the retry after that is still the same user.
        NON_STORABLE_STATUSES = [401, 425, 429].freeze

        # Error codes of the same kind, answered with a status that is stored
        # otherwise: another request, or an earlier payment, held the cart for
        # the moment, the cart's total moved and the buyer has to see it first,
        # the customer has yet to confirm their email, or the company they buy
        # for can't trade yet.
        RETRYABLE_ERROR_CODES = %w[
          cart_already_updated cart_changed company_not_active completion_in_progress email_confirmation_required payment_in_progress
        ].freeze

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
        # the cache as it was. The key is held while the action runs, so a
        # retry arriving before the first attempt finishes is turned away
        # instead of running it a second time.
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

          begin
            yield
            store_idempotent_response if idempotent_response_storable?
          ensure
            release_idempotency_claim
          end
        end

        # Keeps this response from becoming the key's answer, for an action
        # that knows its outcome is momentary (another request held the
        # record, an upstream asked to wait).
        def skip_idempotent_response_storage!
          @idempotency_no_store = true
        end

        def replay_idempotent_response
          key = request.headers[IDEMPOTENCY_HEADER]
          return if key.blank? || key.length > MAX_KEY_LENGTH || caller_identity.nil?

          @idempotency_cache_key = idempotency_cache_key(key)
          return if replay_cached_response

          unless claim_idempotency_key
            @idempotent_replayed = true
            response.headers['Retry-After'] = IN_PROGRESS_RETRY_AFTER.to_s
            return render_error(
              code: ErrorHandler::ERROR_CODES[:idempotency_key_in_progress],
              message: I18n.t('spree.idempotency_key_in_progress'),
              status: :conflict
            )
          end

          # The request that held the key may have finished between the
          # lookup above and the claim: its answer is the one to give.
          replay_cached_response
        end

        # @return [Boolean] whether a stored answer was rendered
        def replay_cached_response
          cached = read_idempotency_entry(@idempotency_cache_key)
          return false unless cached

          @idempotent_replayed = true

          if cached[:fingerprint] != request_fingerprint
            render_error(
              code: ErrorHandler::ERROR_CODES[:idempotency_key_reused],
              message: I18n.t('spree.idempotency_key_reused'),
              status: :unprocessable_content
            )
            return true
          end

          self.response_body = cached[:body]
          self.status = cached[:status]
          response.content_type = cached[:content_type] if cached[:content_type]
          response.headers['Idempotent-Replayed'] = 'true'
          true
        end

        # Takes the key for this request. A cache that cannot take the claim
        # at all (unreachable, or a store without atomic writes) must not
        # refuse every keyed write, so only a claim another request visibly
        # holds, or is taking at this moment, turns this one away.
        #
        # @return [Boolean] whether the request may run
        def claim_idempotency_key
          with_idempotency_claim_lock do
            token = SecureRandom.hex(16)

            if Rails.cache.write(idempotency_lock_key, token, unless_exist: true, expires_in: IDEMPOTENCY_LOCK_TTL)
              @idempotency_claim = token
              next true
            end

            read_idempotency_entry(idempotency_lock_key).blank?
          end
        end

        # Solid Cache locks the key's row, and a new key has no row to lock, so
        # several requests arriving together could each take it. On PostgreSQL
        # a lock of the database stands in for the row until the transaction
        # that writes it ends. False while another request is taking the key.
        def with_idempotency_claim_lock
          return yield unless defined?(SolidCache::Store) && Rails.cache.is_a?(SolidCache::Store)

          Spree.base_class.with_connection do |connection|
            next yield unless connection.adapter_name.match?(/postg/i) && connection.advisory_locks_enabled?

            lock_id = Digest::SHA256.digest(idempotency_lock_key).unpack1('q>')
            connection.transaction { connection.select_value("SELECT pg_try_advisory_xact_lock(#{lock_id})") && yield }
          end
        end

        # Lets go of the key only if this request still holds it: once the
        # claim has expired another request may have taken it.
        def release_idempotency_claim
          return unless @idempotency_claim

          Rails.cache.delete(idempotency_lock_key) if idempotency_claim_held?
        rescue StandardError => e
          Rails.error.report(e, source: 'spree.api.v3.idempotency')
        end

        def idempotency_claim_held?
          read_idempotency_entry(idempotency_lock_key) == @idempotency_claim
        end

        def idempotent_response_storable?
          return false unless @idempotency_cache_key && !@idempotent_replayed && !@idempotency_no_store
          return false if response.status >= 500 || NON_STORABLE_STATUSES.include?(response.status)

          # A request that outlived its claim may have been overtaken by a
          # retry; whatever that retry answered stays the key's answer.
          @idempotency_claim.nil? || idempotency_claim_held?
        end

        def store_idempotent_response
          Rails.cache.write(@idempotency_cache_key, {
            body: response.body,
            status: response.status,
            content_type: response.content_type,
            fingerprint: request_fingerprint
          }, expires_in: IDEMPOTENCY_TTL)
        end

        # Reads what other requests have written since, not what this request
        # saw earlier: the request-local cache (Redis, Memcached and Solid
        # Cache stores) remembers a miss for the rest of the request, so a
        # second lookup would not see an answer stored in between.
        def read_idempotency_entry(key)
          return Rails.cache.read(key) unless Rails.cache.respond_to?(:bypass_local_cache, true)

          Rails.cache.send(:bypass_local_cache) { Rails.cache.read(key) }
        end

        def idempotency_lock_key
          "#{@idempotency_cache_key}:lock"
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

        # Access tokens are renewed every few minutes, so a signed-in user's
        # account remembers the entry the key was first used with: a retry sent
        # with the next token is led to the same answer and the same claim.
        # An OAuth token gets no such link. It may do less than the user who
        # granted it, and a replay comes before its scopes are checked.
        def idempotency_cache_key(key)
          cache_key = idempotency_cache_key_for(caller_identity, key)
          return cache_key unless @jwt_payload && current_user

          account = ['user', @jwt_payload['aud'], current_user.class.name, current_user.id]
          identity = caller_identity.map { |credential| credential.first == 'bearer' ? account : credential }
          account_key = idempotency_cache_key_for(identity, key)
          return cache_key if Rails.cache.write(account_key, cache_key, unless_exist: true, expires_in: 2 * IDEMPOTENCY_TTL)

          # Renewed on every use, and kept longer than an answer: the link then
          # outlives both this request's claim and the answer it may store.
          linked_key = read_idempotency_entry(account_key) || cache_key
          Rails.cache.write(account_key, linked_key, expires_in: 2 * IDEMPOTENCY_TTL)
          linked_key
        end

        def idempotency_cache_key_for(identity, key)
          # The resolved store partitions the namespace: a staff JWT spans
          # stores, and replaying one store's cached response for a request
          # aimed at another would cross store boundaries. The resolved
          # store — not the raw header — so a header naming the default store
          # and no header at all land in the same partition, as they resolve
          # to the same store.
          digest = Digest::SHA256.hexdigest([*identity.flatten, *idempotency_partition, key].join("\0"))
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
