module Spree
  module Api
    module V3
      module Oauth
        # The authorization endpoint a client sends the browser to.
        #
        # It renders nothing itself: consent belongs in the dashboard, where
        # the merchant is already signed in and the screen matches the rest of
        # the admin. This hands the request over with its parameters intact,
        # and the dashboard reads them back through the JSON endpoints under
        # /api/v3/admin/oauth. A request for a customer's account goes to the
        # storefront instead, which uses those under /api/v3/store/oauth.
        #
        # It is a real route rather than a skipped one because RFC 8414
        # requires the metadata document to name an `authorization_endpoint`,
        # and a consumer client refuses a document that advertises the
        # authorization-code flow without one.
        class AuthorizationsController < ActionController::Base
          include Spree::Core::ControllerHelpers::Store

          # The authorization endpoint is reached by a cross-site GET on
          # purpose — a client sends the browser here — and forgery
          # protection never applies to a GET, so `:exception` costs nothing
          # while leaving the endpoint reachable. Nothing is granted here
          # either way: the action only redirects, and consent is submitted
          # to the Admin API under the merchant's own session.
          protect_from_forgery with: :exception

          # Anyone can open this address without signing in.
          rate_limit to: Spree::Api::Config[:rate_limit_refresh], within: Spree::Api::Config[:rate_limit_window].seconds,
                     store: Rails.cache, name: 'oauth-authorize', with: -> { render_rate_limited }

          # Carried across to the dashboard. Everything else is dropped, so a
          # crafted link cannot smuggle extra parameters into the consent page.
          FORWARDED_PARAMETERS = %w[
            client_id redirect_uri response_type scope state
            code_challenge code_challenge_method resource
          ].freeze

          def new
            return answer_customer_request if customer_request?
            return refuse_target if unknown_resource?

            redirect_to consent_url, allow_other_host: true
          end

          private

          def render_rate_limited
            response.headers['Retry-After'] = Spree::Api::Config[:rate_limit_window].to_s
            render plain: 'Too many requests. Please retry later.', status: :too_many_requests
          end

          # The resource says whose account the client wants, and customer
          # scopes on their own do too: no staff grant carries them, so a
          # storefront address nobody has is refused rather than sent to staff
          # sign-in. A client that asks for every scope the server lists still
          # reaches staff sign-in where customers cannot sign in at all.
          def customer_request?
            return true if requested_indicators.any? { |indicator| Spree::Api::Oauth.resource_matches?(:store, indicator) }

            scopes = params[:scope].to_s.split
            return false unless scopes.intersect?(Spree::Api::Oauth::UCP_SCOPES)
            return true if (scopes - Spree::Api::Oauth::UCP_SCOPES).empty?

            requested_indicators.empty? && Spree::Api::Oauth.store_address(customer_store).present?
          end

          # Only the customer can approve, signed in at the storefront.
          def answer_customer_request
            address = Spree::Api::Oauth.store_address(customer_store)
            return refuse_target if address.nil?

            redirect_to "#{address.delete_suffix(Spree::Api::Oauth::STORE_PATH)}/account/authorize?#{forwarded_query}", allow_other_host: true
          end

          # The store the request names. A registered client opens only its
          # own. A client nobody registered that names no resource says
          # nothing about which one it wants, so it is answered only where
          # there is a single store, and never sent to a default one.
          #
          # @return [Spree::Store, nil]
          def customer_store
            if (store = client_application&.store)
              address = Spree::Api::Oauth.store_address(store)
              return requested_indicators.all? { |indicator| Spree::Api::Oauth.store_address_of(indicator) == address } ? store : nil
            end

            stores = requested_indicators.map { |indicator| Spree::Api::Oauth.store_for_resource(indicator) }.uniq
            stores = Spree::Store.limit(2).to_a if stores.empty?
            stores.first if stores.one?
          end

          # RFC 8707: a resource on an address this installation does not
          # answer on is refused before the merchant is asked anything. A
          # client known by its metadata document carries on to the dashboard,
          # whose consent endpoint refuses it (see {refuse_target}).
          def unknown_resource?
            requested_indicators.any? && !Spree::Api::Oauth.indicators_valid?(requested_indicators) && refusal_redirect.present?
          end

          # Answers `invalid_target`: to the client once its redirect URI is
          # verified as registered, and to the browser otherwise.
          def refuse_target
            return redirect_to(refusal_redirect, allow_other_host: true) if refusal_redirect

            render plain: 'This application did not name a store whose customers can sign in to it.', status: :bad_request
          end

          # Nil for a client known by its metadata document: anyone can
          # publish a document, so its redirect URI is trusted only once a
          # person approves it. Redirecting there would let any site use
          # this address as an open redirect (RFC 9700 §4.11.2).
          #
          # @return [String, nil]
          def refusal_redirect
            return @refusal_redirect if defined?(@refusal_redirect)

            @refusal_redirect = client_from_document? ? nil : registered_client_refusal
          end

          def registered_client_refusal
            client = params.permit(:client_id, :redirect_uri, :state).to_h.symbolize_keys
            pre_auth = ::Doorkeeper::OAuth::PreAuthorization.new(::Doorkeeper.config, client)
            return unless pre_auth.client_valid?

            response = ::Doorkeeper::OAuth::ErrorResponse.new(
              name: :invalid_target, state: client[:state], redirect_uri: pre_auth.redirect_uri,
              response_on_fragment: params[:response_mode] == 'fragment', issuer: ::Doorkeeper.config.issuer
            )
            response.redirect_uri if response.redirectable?
          end

          def requested_indicators
            @requested_indicators ||= Array(params[:resource]).flat_map { |value| value.to_s.split }
          end

          # The client id names the store, not the hostname. An installation
          # serving several stores from one API origin would otherwise send
          # every consent to whichever store that host happens to resolve as,
          # and the merchant would approve on the wrong one.
          #
          # A client read from its metadata document belongs to no store, so
          # nothing here says which one is meant: the dashboard asks.
          def consent_url
            base = Spree::Stores::DashboardUrl.call(store: current_store)
            return "#{base}/connect?#{forwarded_query}" if client_from_document?

            "#{base}/#{current_store.prefixed_id}/oauth/authorize?#{forwarded_query}"
          end

          # A list is dropped by `permit`, and consent would then take the
          # request for one that names no resource, so it is sent as a string.
          def forwarded_query
            params.permit(*FORWARDED_PARAMETERS).to_h.merge(resource: requested_indicators.join(' ')).compact_blank.to_query
          end

          # The client's store wins over the hostname's, and is looked up
          # before the hostname is resolved at all: resolving it assigns the
          # default store to Spree::Current, and an app scoping queries by
          # that store would then never find another store's client.
          #
          # @return [Spree::Store, nil]
          def current_store
            @current_store ||= client_application&.store || super
          end

          def client_from_document?
            ::Doorkeeper::OAuth::ClientIdMetadataDocument.url?(params[:client_id])
          end

          # @return [Spree::OauthApplication, nil]
          def client_application
            return if params[:client_id].blank? || client_from_document?

            Spree::OauthApplication.find_by(uid: params[:client_id])
          end
        end
      end
    end
  end
end
