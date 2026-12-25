module Spree
  module Api
    module V3
      # The consent step the back office and the storefront share: a signed-in
      # person sees what a client asks for, then approves or denies it.
      #
      # The including controller defines what its surface may hand over:
      # +pre_authorization_params+, +granted_scopes+, +credential_still_live?+
      # and +redirect_serializer+.
      module OauthConsent
        extend ActiveSupport::Concern

        # Raised when Doorkeeper refuses the bounded pre-authorization.
        # An exception rather than a render, because the refusal happens
        # inside a helper the action reads a value from — returning there
        # would hand the action a rendered body to call methods on.
        class InvalidAuthorization < StandardError; end

        UNREADABLE_CLIENT = 'The details this application publishes about itself could not be read or are not valid.'.freeze

        included do
          rescue_from InvalidAuthorization do |error|
            render_error(
              code: ErrorHandler::ERROR_CODES[:resource_invalid],
              message: error.message,
              status: :unprocessable_content
            )
          end
        end

        def destroy
          render_redirect(code_request.deny.redirect_uri)
        end

        private

        # The approver's row is locked first. A password change holds that
        # lock while it revokes the person's grants and tokens, so a
        # consent from a credential that change ended waits for it, and is
        # then refused rather than leaving a grant the revocation never saw.
        #
        # The client's row is locked too, so that the daily cleanup of
        # clients nobody approved cannot delete it under the new grant.
        def approve_authorization
          current_actor.with_lock do
            next render_credential_ended unless credential_still_live?

            @pre_auth.client.application.lock!
            render_redirect(granted_code_request.authorize.redirect_uri)
          end
        end

        def render_redirect(uri)
          redirect = Spree::OauthRedirect.new(redirect_uri: uri)

          render json: redirect_serializer.new(redirect).to_h
        end

        def render_credential_ended
          render_error(
            code: ErrorHandler::ERROR_CODES[:authentication_required],
            message: 'Your password changed after you signed in. Sign in again to connect this application.',
            status: :unauthorized
          )
        end

        # Doorkeeper resolves a client id globally, so without this a
        # person in one store could consent to another store's registered
        # client. Reading it through the store's own association turns
        # that into a 404.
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
            code: ErrorHandler::ERROR_CODES[:record_not_found],
            message: from_document ? UNREADABLE_CLIENT : 'Unknown application.',
            status: :not_found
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
            code: ErrorHandler::ERROR_CODES[:resource_invalid],
            message: @pre_auth.error_response.body[:error_description].to_s,
            status: :unprocessable_content
          )
        end

        # @return [Array<String>]
        def requested_indicators
          @requested_indicators ||= Array(params[:resource]).flat_map { |value| value.to_s.split }
        end

        def client_name
          @pre_auth.client&.application&.name.presence || 'An application'
        end

        # Doorkeeper's own request object builds both redirects. Hand-
        # rolling them means getting out-of-band clients, fragment
        # response mode and the RFC 9207 issuer parameter right by hand,
        # which is exactly the work the gem is here to do.
        def code_request
          @code_request ||= code_request_for(@pre_auth)
        end

        # The same thing, over a pre-authorization whose scope has been
        # cut to what this person can actually hand over. Rebuilt rather
        # than mutated, because the scope is read in several places on
        # the way to the grant.
        def granted_code_request
          bounded = ::Doorkeeper::OAuth::PreAuthorization.new(
            ::Doorkeeper.config,
            pre_authorization_params.merge(scope: granted_scopes.join(' ')),
            current_actor
          )

          # Validation is what resolves `client`, and the grant is written
          # from `pre_auth.client.id` — an unvalidated pre-authorization
          # carries a nil client and fails deep inside the gem.
          raise InvalidAuthorization, bounded.error_response.body[:error_description].to_s unless
            bounded.authorizable?

          code_request_for(bounded)
        end

        def code_request_for(pre_auth)
          ::Doorkeeper::OAuth::CodeRequest.new(pre_auth, current_actor)
        end
      end
    end
  end
end
