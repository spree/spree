module Spree
  module Api
    module V3
      module Admin
        module Oauth
          # The consent step, as JSON for the dashboard to render.
          #
          # `show` describes what a client is asking for so the dashboard can
          # draw a consent screen in its own design system, with the admin
          # already signed in. `create` grants it and answers with the
          # redirect the browser should follow; `destroy` denies it.
          #
          # Doorkeeper's own controller is not used: it renders HTML and runs
          # its own login, and the dashboard already knows who is signed in.
          class AuthorizationsController < Spree::Api::V3::Admin::BaseController
            # Consent is a person's decision about their own authority, and a
            # secret key has no human behind it, so there is no scope that
            # could make this callable with one — `require_signed_in_admin!`
            # refuses a key outright. Skipped for every principal rather than
            # JWT-only, because leaving the key path in the scope machinery
            # asks this controller for a `scoped_resource` it cannot
            # meaningfully name.
            skip_scope_check!

            # Raised when Doorkeeper refuses the bounded pre-authorization.
            # An exception rather than a render, because the refusal happens
            # inside a helper the action reads a value from — returning there
            # would hand the action a rendered body to call methods on.
            class InvalidAuthorization < StandardError; end

            UNCONFIGURED_ORIGIN = 'This store cannot connect applications until its public address is set (SPREE_HOST).'.freeze
            UNREADABLE_CLIENT = 'The details this application publishes about itself could not be read or are not valid.'.freeze

            rescue_from InvalidAuthorization do |error|
              render_error(
                code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:resource_invalid],
                message: error.message,
                status: :unprocessable_content
              )
            end

            before_action :require_signed_in_admin!
            before_action :require_connect_permission!
            before_action :require_client_of_this_store!
            before_action :require_known_resource!, except: :destroy
            before_action :load_pre_authorization
            before_action :require_something_to_grant!, only: :create

            def show
              request = Spree::OauthConsentRequest.new(
                client_name: client_name,
                scopes: requested_permissions,
                # What the merchant may hand over, which is the intersection
                # of what the client asked for and what they themselves hold.
                # A grant can only ever narrow their own authority, so
                # offering more than they have would be offering a refusal.
                grantable_scopes: grantable_scopes,
                resource: requested_resource,
                redirect_uri: @pre_auth.redirect_uri
              )

              render json: Spree.api.admin_oauth_consent_request_serializer.new(request).to_h
            end

            # The merchant may approve less than the client asked for, and
            # never more than they themselves hold.
            #
            # The ceiling is applied here rather than trusted from the
            # request. Doorkeeper validates a requested scope against the
            # catalog, not against the person, so a crafted POST naming
            # `write_settings` would otherwise be recorded verbatim on a
            # staffer who holds only `read_products` — and a grant is a
            # standing ceiling, so it would widen on its own the day that
            # person is promoted.
            #
            # The approver's row is locked first. A password change holds that
            # lock while it revokes the person's grants and tokens, so a
            # consent from a credential that change ended waits for it, and is
            # then refused rather than leaving a grant the revocation never saw.
            #
            # The client's row is locked too, so that the daily cleanup of
            # clients nobody approved cannot delete it under the new grant.
            def create
              current_actor.with_lock do
                next render_credential_ended unless credential_still_live?

                @pre_auth.client.application.lock!
                render_redirect(granted_code_request.authorize.redirect_uri)
              end
            end

            def destroy
              render_redirect(code_request.deny.redirect_uri)
            end

            private

            # Read again under the lock: the request authenticated before it
            # was taken, and a password change may have ended its credential
            # since. An OAuth token is then revoked; a dashboard session was
            # signed for the old password.
            def credential_still_live?
              return admin_oauth_token.reload.accessible? if admin_oauth_token

              jwt_for_current_password?
            end

            def render_credential_ended
              render_error(
                code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:authentication_required],
                message: 'Your password changed after you signed in. Sign in again to connect this application.',
                status: :unauthorized
              )
            end

            def render_redirect(uri)
              redirect = Spree::OauthRedirect.new(redirect_uri: uri)

              render json: Spree.api.admin_oauth_redirect_serializer.new(redirect).to_h
            end

            # A secret key authenticates but is not a person; `current_actor`
            # returns the key in that case, and a grant must belong to a user.
            # Connecting an agent is store configuration, like the screen that
            # lists what is connected and the button that revokes one.
            #
            # Narrowing a grant to the approver's own permissions bounds what
            # the agent may do; it does not answer who may hand a third party
            # a standing credential at all. A staffer who cannot revoke an
            # agent should not be able to connect one.
            def require_connect_permission!
              # Narrowed too: connecting an agent is a write a delegated
              # credential must hold in its own scopes, not merely inherit.
              return if holds_permission?('write_oauth_applications') &&
                        current_ability.can?(:update, Spree::OauthApplication)

              render_error(
                code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:access_denied],
                message: 'You do not have permission to connect an agent to this store.',
                status: :forbidden
              )
            end

            def require_signed_in_admin!
              return if current_actor.is_a?(Spree.admin_user_class)

              render_error(
                code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:access_denied],
                message: 'Only a signed-in admin user can authorize an application.',
                status: :forbidden
              )
            end

            # Doorkeeper resolves a client id globally, so without this an
            # admin of one store could consent to another store's registered
            # client. Reading it through the store's own association turns
            # that into a 404, the same defence every other admin lookup
            # uses.
            #
            # A client id that is the address of a metadata document is read
            # first, because its first visit is what records the client. It
            # belongs to no store, so any store may connect it.
            def require_client_of_this_store!
              client_id = params[:client_id].to_s
              metadata_document = ::Doorkeeper::OAuth::ClientIdMetadataDocument
              from_document = metadata_document.url?(client_id)
              application = from_document ? metadata_document.application(client_id) : current_store.oauth_applications.find_by(uid: client_id)
              return if application && (application.from_document? || application.store_id == current_store.id)

              render_error(
                code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:record_not_found],
                message: from_document ? UNREADABLE_CLIENT : 'Unknown application.',
                status: :not_found
              )
            end

            # A client names the address it was given. One this installation
            # does not answer on means the client was pointed at someone
            # else's server, which would receive the token and replay it here,
            # so the merchant is never asked to approve it.
            #
            # One asking for the store wants a customer's account, which is
            # not a staff member's to hand over, and must not leave with
            # access to the Admin API instead.
            def require_known_resource!
              return render_customer_resource if requested_indicators.any? { |indicator| Spree::Api::Oauth.resource_matches?(:store, indicator) }

              known = requested_indicators.empty? || Spree::Api::Oauth.indicators_valid?(requested_indicators)
              return if known && requested_resource.present?

              render_error(
                code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:resource_invalid],
                message: known ? UNCONFIGURED_ORIGIN : 'This application asked for access to an address this store does not serve.',
                status: :unprocessable_content
              )
            end

            def render_customer_resource
              render_error(
                code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:resource_invalid],
                message: 'This application asked for access to a customer account, which only the customer can approve.',
                status: :unprocessable_content
              )
            end

            def load_pre_authorization
              @pre_auth = ::Doorkeeper::OAuth::PreAuthorization.new(
                ::Doorkeeper.config,
                pre_authorization_params,
                current_actor
              )

              # Declining issues nothing, so it needs only a known client and
              # callback: an address removed while the consent screen was open
              # must not leave the client waiting for an answer.
              return if action_name == 'destroy' ? @pre_auth.client_valid? : @pre_auth.authorizable?

              render_error(
                code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:resource_invalid],
                message: @pre_auth.error_response.body[:error_description].to_s,
                status: :unprocessable_content
              )
            end

            # What this person can actually grant: the requested scopes minus
            # anything their own role does not carry.
            #
            # @return [Array<String>]
            # Every individual permission the merchant could hand over, which
            # is what the consent screen draws a row for.
            def grantable_scopes
              requested = Spree.permissions.expand_keys(@pre_auth.scopes.to_a)

              # `staff_permission_keys` rather than the role's own keys: when
              # the request arrived on a delegated credential it is already
              # narrowed to that credential's scopes. Reading the role
              # directly let an agent holding `read_products` approve itself
              # a grant carrying everything its owner can do.
              (requested & staff_permission_keys).sort
            end



            # Symbol keys: PreAuthorization reads them that way, and a hash of
            # strings silently produces an unauthorizable request.
            def pre_authorization_params
              params.permit(
                :client_id, :redirect_uri, :response_type, :state, :scope,
                :code_challenge, :code_challenge_method, :response_mode
              ).to_h.symbolize_keys.
                merge(scope: known_scopes).
                # The audience the grant is written with. Resolved rather
                # than carried through raw, so a client that names nothing —
                # the indicator is optional and most omit it — still gets a
                # grant bound to the Admin API instead of to nothing.
                merge(resource: requested_resource).
                # The store the grant opens: the one the merchant is in, never
                # one the request names.
                merge(store_id: current_store.id)
            end

            # The requested scopes this server knows, with the rest dropped.
            #
            # RFC 6749 §3.3 lets an authorization server ignore part of a
            # requested scope, and the consent screen narrows to what the
            # approver holds regardless. Refusing the whole request instead
            # fails a client that cached an older catalogue — and the MCP
            # spec tells a client to ask for everything it was once told
            # about, so a scope we stop offering would lock out every client
            # that discovered us before.
            def known_scopes
              accepted = Spree::Api::Oauth.staff_scope_keys.map(&:to_s)

              params[:scope].to_s.split.select { |scope| accepted.include?(scope) }.join(' ')
            end

            # The audiences the grant is bound to.
            #
            # Every grant is bound to the Admin API, whatever the client
            # asked for. The MCP endpoint lives inside that API and
            # authenticates the same way, so one audience serves both — and
            # a tool call, which reaches data by dispatching into the Admin
            # API with this same token, is not left carrying a credential
            # bound to a path the Admin API does not serve.
            #
            # The indicator a client sends is honoured only when it names the
            # Admin API at an address this installation answers on
            # (Spree::Api::Oauth.application_origins), and is then kept as
            # sent, because the token request repeats it and is compared with
            # the grant character for character. Any other origin is never
            # copied into a grant.
            def requested_resource
              indicator = requested_indicators.first
              return indicator if Spree::Api::Oauth.resource_matches?(:admin, indicator)

              Spree::Api::Oauth.resource_identifier(:admin)
            end

            # @return [Array<String>]
            def requested_indicators
              @requested_indicators ||= Array(params[:resource]).flat_map { |value| value.to_s.split }
            end


            # Every capability the requested scopes imply, so a merchant sees
            # what they are actually granting rather than only the shorthand
            # the client named.
            def requested_permissions
              Spree.permissions.expand_keys(@pre_auth.scopes.to_a).sort
            end

            def client_name
              @pre_auth.client&.application&.name.presence || 'An application'
            end

            # Doorkeeper's own request object builds both redirects. Hand-
            # rolling them means getting out-of-band clients, fragment
            # response mode and the RFC 9207 issuer parameter right by hand,
            # which is exactly the work the gem is here to do.
            def code_request
              @code_request ||= ::Doorkeeper::OAuth::CodeRequest.new(@pre_auth, current_actor)
            end

            # The same thing, over a pre-authorization whose scope has been
            # cut to what this person can actually hand over. Rebuilt rather
            # than mutated, because the scope is read in several places on
            # the way to the grant.
            # A grant that carries nothing is not a grant. It happens when the
            # merchant clears every box, or when the client asks only for
            # permissions this person does not hold, and it would otherwise
            # mint a token that authorizes nothing while the client reports a
            # successful connection and the merchant sees the application
            # listed as connected.
            def require_something_to_grant!
              return if grantable_scopes.any?

              render_error(
                code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:resource_invalid],
                message: 'Select at least one permission to grant.',
                status: :unprocessable_content
              )
            end

            def granted_code_request
              bounded = ::Doorkeeper::OAuth::PreAuthorization.new(
                ::Doorkeeper.config,
                pre_authorization_params.merge(scope: grantable_scopes.join(' ')),
                current_actor
              )

              # Validation is what resolves `client`, and the grant is written
              # from `pre_auth.client.id` — an unvalidated pre-authorization
              # carries a nil client and fails deep inside the gem.
              raise InvalidAuthorization, bounded.error_response.body[:error_description].to_s unless
                bounded.authorizable?

              ::Doorkeeper::OAuth::CodeRequest.new(bounded, current_actor)
            end
          end
        end
      end
    end
  end
end
