module Spree
  module Api
    module V3
      # Lets an application a customer connected, such as a shopping agent, act
      # for them in the Store API: its OAuth token is sent as the bearer token,
      # in place of the customer's own JWT.
      #
      # An action takes such a token only when its controller names the scope it
      # needs:
      #
      #   accepts_customer_grant 'dev.ucp.shopping.order:read', only: %i[index show]
      #
      # Every other action refuses it, whatever its scopes, so a new endpoint
      # stays closed to applications until someone chooses its scope.
      module CustomerGrants
        extend ActiveSupport::Concern

        # What Doorkeeper issues. Other bearers that are no JWT, such as an API
        # key or the word "undefined", are ignored as they always were.
        TOKEN_FORMAT = /\A[\w-]{43}\z/

        included do
          class_attribute :_customer_grant_scopes, instance_accessor: false, default: {}.freeze
        end

        class_methods do
          # @param scope [String] one of Spree::Api::Oauth::UCP_SCOPES
          # @param only [Array<Symbol>, Symbol] the actions it opens, always
          #   named, so an action added later is not opened with them
          def accepts_customer_grant(scope, only:)
            raise ArgumentError, "Unknown customer scope: #{scope}" unless Spree::Api::Oauth::UCP_SCOPES.include?(scope)

            self._customer_grant_scopes = _customer_grant_scopes.merge(Array(only).to_h { |action| [action.to_s, scope] }).freeze
          end
        end

        # The scope is checked here, with the token, rather than in a callback
        # of its own: a stored answer to an Idempotency-Key is replayed right
        # after authentication, and must not reach a token without the scope.
        def authenticate_user
          return (unknown_customer_grant? ? refuse_customer_grant : super) if customer_grant.nil?

          @current_user = nil
          # The missing API key is what gets reported then.
          return if current_store.nil?

          customer = customer_behind_grant
          return refuse_customer_grant if customer.nil?

          # Doorkeeper ends a refresh token once the access token it was
          # exchanged for is used, but only in its own lookup.
          customer_grant.revoke_previous_refresh_token!

          @current_user = customer if authorize_customer_grant!
        end

        protected

        # Gift card codes and download links are the customer's own credentials,
        # so an application reads an order without them.
        def serializer_params
          customer_grant ? super.merge(hide_credentials: true) : super
        end

        # The OAuth token this request carries, whoever it belongs to and
        # whether or not it still works. A JWT, which has dots, is never one.
        #
        # @return [Spree::OauthAccessToken, nil]
        def customer_grant
          return @customer_grant if defined?(@customer_grant)

          token = extract_token
          @customer_grant = (Spree::OauthAccessToken.by_token(token) if token.is_a?(String) && token.present? && token.exclude?('.'))
        end

        # Whether the caller may do what a scope covers, for an action that
        # needs more than its own. Always so without an application.
        #
        # @param scope [String]
        # @return [Boolean]
        def customer_grant_allows?(scope)
          customer_grant.nil? || customer_grant.includes_scope?(scope)
        end

        # The scopes this request needs of a grant. Override to ask for more
        # when what is sent reaches further than the action itself.
        #
        # @return [Array<String>] empty when the action refuses every grant
        def required_customer_scopes
          [self.class._customer_grant_scopes[action_name]].compact
        end

        private

        # Deleting an application deletes its tokens too. Its next call has to
        # hear that, and not carry on as a guest.
        def unknown_customer_grant?
          current_store.present? && request.authorization.to_s.start_with?('Bearer ') && extract_token.to_s.match?(TOKEN_FORMAT)
        end

        # @return [Spree.customer_class, nil]
        def customer_behind_grant
          return unless customer_grant.accessible? && customer_grant.store_id == current_store.id
          return unless Spree::Api::Oauth.audience_matches?(customer_grant, :store)
          return unless customer_grant.resource_owner_type == Spree.customer_class.polymorphic_name

          customer_from(customer_grant.resource_owner_id)
        rescue ActiveRecord::RecordNotFound
          nil
        end

        def refuse_customer_grant
          render_error(
            code: ErrorHandler::ERROR_CODES[:invalid_token],
            message: 'The access token is invalid, has expired or is not for this store.',
            status: :unauthorized
          )
        end

        # @return [Boolean] false when a response was rendered
        def authorize_customer_grant!
          required = required_customer_scopes
          missing = required.find { |scope| !customer_grant_allows?(scope) }
          return true if required.any? && missing.nil?

          render_error(
            code: ErrorHandler::ERROR_CODES[:access_denied],
            message: missing ? "Access token lacks scope: #{missing}" : 'Connected applications cannot use this endpoint.',
            status: :forbidden,
            details: ({ required_scope: missing } if missing)
          )
          false
        end
      end
    end
  end
end
