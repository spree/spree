module Spree
  module Api
    module V3
      class BaseController < ActionController::API
        # API v3 uses flat params — disable Rails' automatic parameter wrapping
        wrap_parameters false

        include ActiveStorage::SetCurrent
        include CanCan::ControllerAdditions
        include Spree::Core::ControllerHelpers::Store
        include Spree::Api::V3::LocaleAndCurrency
        include Spree::Api::V3::JwtAuthentication
        include Spree::Api::V3::ApiKeyAuthentication
        include Spree::Api::V3::ErrorHandler
        include Spree::Api::V3::MoneyParams
        include Spree::Api::V3::RequestParams
        include Spree::Api::V3::SecurityHeaders
        include Spree::Api::V3::ServiceLinks
        include Spree::Api::V3::ResourceSerializer
        include Spree::Api::V3::ClientIp
        include Spree::Api::V3::RateLimitHeaders
        include Spree::Api::V3::Idempotent
        include Pagy::Method

        RATE_LIMIT_RESPONSE = -> { render_rate_limited }

        # One global budget per caller (see RateLimitHeaders for the bucket
        # rules); the three declarations are mutually exclusive so a request
        # only ever counts against one ceiling.
        rate_limit to: Spree::Api::Config[:rate_limit_per_secret_key], within: Spree::Api::Config[:rate_limit_window].seconds,
                   store: Rails.cache,
                   scope: RateLimitHeaders::RATE_LIMIT_SCOPE,
                   by: :rate_limit_bucket,
                   with: RATE_LIMIT_RESPONSE,
                   if: %i[count_against_api_wide_limit? known_secret_key_request?]

        rate_limit to: Spree::Api::Config[:rate_limit_per_server_key], within: Spree::Api::Config[:rate_limit_window].seconds,
                   store: Rails.cache,
                   scope: RateLimitHeaders::RATE_LIMIT_SCOPE,
                   by: :rate_limit_bucket,
                   with: RATE_LIMIT_RESPONSE,
                   if: %i[count_against_api_wide_limit? server_side_request_without_buyer?]

        rate_limit to: Spree::Api::Config[:rate_limit_per_key], within: Spree::Api::Config[:rate_limit_window].seconds,
                   store: Rails.cache,
                   scope: RateLimitHeaders::RATE_LIMIT_SCOPE,
                   by: :rate_limit_bucket,
                   with: RATE_LIMIT_RESPONSE,
                   if: :count_against_api_wide_limit?,
                   unless: -> { known_secret_key_request? || server_side_request_without_buyer? }

        # After the API-wide limits, so a malformed header still counts, but
        # ahead of every endpoint's own limit.
        before_action :reject_invalid_buyer_ip

        # Cross-store leak tripwire, active in development/test only:
        # registered ahead of the authentication callbacks so resource
        # lookups run inside the guarded window. Deliberately global lookups
        # (credential searches) opt out with Spree::StoreScopeGuard.skip.
        around_action { |_controller, action| Spree::StoreScopeGuard.watch(&action) }

        # Optional JWT authentication by default
        before_action :authenticate_user
        replay_idempotent_requests_after_authentication

        protected

        # Paginates a list held in memory. The whole list is one page unless the
        # caller asks for less: clients read these lists in full.
        #
        # @param entries [Array]
        # @return [Array] the requested page
        def paginate_whole(entries)
          @pagy, page = pagy(:offset, entries, limit: [entries.size, 1].max)
          page
        end

        # Metadata for collection responses
        # @return [Hash] pagination metadata
        def collection_meta(_collection)
          return {} unless @pagy

          {
            page: @pagy.page,
            limit: @pagy.limit,
            count: @pagy.count,
            pages: @pagy.pages,
            from: @pagy.from,
            to: @pagy.to,
            in: @pagy.in,
            previous: @pagy.previous,
            next: @pagy.next
          }
        end

        # A request parameter, only when it arrived as a string. `token[]=x`
        # and `token[k]=x` parse to an Array and a Hash, which token lookups
        # and verifiers built for a string cannot read.
        #
        # @param key [Symbol]
        # @return [String, nil]
        def string_param(key)
          value = params[key]
          value if value.is_a?(String)
        end

        # Refuses a throttled request. Must render (not return a value) —
        # Rails runs `with:` responders via instance_exec inside a
        # before_action, where only render/redirect halts the chain. Headers
        # are set here because a halted chain skips after_actions, so
        # RateLimitHeaders never runs for a 429. Endpoint throttles pass the
        # +limit+ that actually tripped so the header reports their ceiling,
        # not the API-wide one.
        # An endpoint counted over its own window passes that as +retry_after+.
        def render_rate_limited(limit: rate_limit_ceiling, retry_after: Spree::Api::Config[:rate_limit_window])
          response.headers['Retry-After'] = retry_after.to_i.to_s
          response.headers['X-RateLimit-Limit'] = limit.to_s
          response.headers['X-RateLimit-Remaining'] = '0'
          render json: { error: { code: 'rate_limit_exceeded', message: 'Too many requests. Please retry later.' } },
                 status: :too_many_requests
        end

        # Guest authorization for a specific order or cart. Defined here
        # because Store::BaseController and Store::ResourceController anchor
        # parallel inheritance branches — both need it.
        def order_token
          request.headers['x-spree-token']
        end

        # Renders a workflow's result: the serialized record on success, its
        # errors otherwise.
        def render_result(result, status: :ok)
          if result.success?
            render json: serialize_resource(result.value), status: status
          else
            render_result_error(result)
          end
        end

        # Renders a failed service/workflow Result: validation errors become a
        # 422 field-error payload, anything else a plain service error. Shared
        # by both APIs — Store endpoints surface workflow failures (a rejected
        # return, a vetoed cart add) the same way Admin ones do. +code+ names
        # the service error.
        def render_result_error(result, code: ERROR_CODES[:processing_error])
          error = result.error
          errors = error.respond_to?(:value) ? error.value : error

          if errors.is_a?(ActiveModel::Errors)
            render_validation_error(errors)
          else
            # The unwrapped value, so a workflow's rejection symbol reaches
            # the branch that translates it rather than the one that prints
            # the wrapper.
            render_service_error(errors, code: code)
          end
        end

        # Override to use current_user from JWT authentication
        # @return [Spree.customer_class]
        def spree_current_user
          current_user
        end

        alias try_spree_current_user spree_current_user

        # Who performed this request, for the associations that record it —
        # `canceler`, `approver`, `created_by` and their siblings. Answers the
        # signed-in user here; the Admin branch prefers the authenticating
        # secret key, because a key-made write must record the key rather than
        # nobody (see docs/plans/6.0-action-actors.md).
        #
        # Deliberately not `current_api_key || current_user` at this level: on
        # a Store API request the key is the storefront's publishable one, and
        # a customer's own action is not the storefront's.
        #
        # @return [Object, nil] a member of Spree.actor_classes
        def current_actor
          try_spree_current_user
        end

        # Runs once every before_action, authentication included, has passed,
        # in every API: each event the action publishes names who acted
        # (docs/plans/6.1-order-timeline.md).
        def send_action(...)
          Spree::Current.actor = current_actor
          super
        end

        # CanCanCan ability, built from the swappable
        # `Spree::Dependencies.ability_class` (Spree::Ability by default).
        # @return [Spree::Ability]
        def current_ability
          @current_ability ||= Spree.ability_class.new(current_user, ability_options)
        end

        # Options passed to the CanCanCan ability
        # @return [Hash]
        def ability_options
          { store: current_store }
        end
      end
    end
  end
end
