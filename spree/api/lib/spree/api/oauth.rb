module Spree
  module Api
    # OAuth 2.1 authorization server for the Spree API.
    #
    # Spree is the authorization server here, not a client of one: a
    # self-hosted store has no external identity provider to delegate to, and
    # requiring one would exclude the installations this exists for. This is
    # the opposite direction from SSO login, which makes Spree an OIDC client
    # so staff can sign in through a provider; the two share a spec family and
    # almost no code.
    #
    # The first consumer is the Admin MCP server, whose consumer clients
    # (hosted connectors) accept no other credential. A marketplace app or a
    # merchant-approved integration is the same flow with a different client,
    # which is why this lives in `spree_api` rather than in any one gem that
    # happens to need it.
    module Oauth
      # Whether a redirect URI points at the machine the client runs on: an IP
      # literal (`127.0.0.1`, `[::1]`) or `localhost`. Doorkeeper ignores the
      # port of exactly these (RFC 8252 §7.3), and matches `localhost` only in
      # lowercase.
      #
      # @param uri [URI, String]
      # @return [Boolean]
      def self.loopback_uri?(uri)
        host = uri.respond_to?(:host) ? uri.host : URI.parse(uri.to_s).host
        return false if host.blank?
        return true if host == 'localhost'

        IPAddr.new(host).loopback?
      rescue StandardError
        false
      end

      # Whether a redirect URI may use plain http: only a loopback one, which
      # never leaves the machine.
      #
      # @param uri [URI, String]
      # @return [Boolean]
      def self.local_redirect_uri?(uri)
        loopback_uri?(uri)
      end

      # Protected resources, each registered by the surface that owns it as a
      # path relative to this application's own origin.
      #
      #   Spree::Api::Oauth.register_resource(:admin, '/api/v3/admin')
      #
      # A path rather than a full URL because the identifier must equal the
      # URL the client was actually pointed at: the origin comes from the
      # request where there is one, and from the application's configured
      # URL options otherwise. A store's own `url` column is deliberately not
      # consulted — it describes the storefront, which is frequently neither
      # the host nor the scheme the Admin API answers on.
      mattr_accessor :resources, default: {}

      # What a customer can let a shopping agent do on their account: the
      # scopes the Universal Commerce Protocol names. No staff permission has
      # these names, and a grant never carries both kinds.
      UCP_SCOPES = %w[
        dev.ucp.shopping.order:read
        dev.ucp.shopping.order:manage
        dev.ucp.shopping.checkout:manage
        dev.ucp.shopping.cart:manage
      ].freeze

      # A code is exchanged only for the store it was approved for. Without one,
      # deleted since or never recorded, its token would open nothing.
      #
      # Connecting a client again ends the person's earlier access through it,
      # for the store they approved only. A client read from its metadata
      # document serves every store, and Doorkeeper would end their access to
      # the others too.
      module ExchangeWithinStore
        private

        def validate_grant_accessible
          super && grant.store.present?
        end

        def revoke_previous_tokens(application, resource_owner)
          Spree::OauthAccessToken.for_store(grant.store).revoke_all_for(application.id, resource_owner)
        end
      end

      # Doorkeeper's scope vocabulary, read from the permission catalog when
      # asked rather than copied into the configuration at boot.
      #
      # A copy goes stale. The host's `Spree.config` block and the install
      # template's `after_initialize` block, the places the generators and
      # docs say to call `register_scope`, run after this engine's own
      # `after_initialize`, so a scope registered there missed the copy.
      # Discovery and the consent screen read the catalog live and offered
      # that scope, Doorkeeper refused it, and a client asking for everything
      # it was offered got "The requested scope is invalid".
      #
      # Prepended to the class rather than one configuration instance,
      # because `Doorkeeper.configure` builds a new instance each time it
      # runs, a host's own `doorkeeper.rb` included. Scopes a host names there
      # are kept beside the catalog's.
      module LiveScopes
        def optional_scopes
          super + Spree::Api::Oauth.staff_scope_keys + UCP_SCOPES
        end

        def scopes
          default_scopes + optional_scopes
        end

        # What a client known from its metadata document may ask for: every
        # scope, unless the host names its own list. Doorkeeper refuses a
        # document that names no scope when there is neither a list nor a
        # default scope, and Claude's and ChatGPT's documents name none.
        def client_id_metadata_document_scopes
          super || scopes
        end
      end

      # The path agents reach a store at, on its storefront's own domain.
      STORE_PATH = '/mcp'.freeze

      # Writes the store's address the one way {resource_identifier} does,
      # before Doorkeeper compares it with the grant's character for
      # character. A client may send the same address with a capital letter,
      # the default port or a trailing slash.
      module CanonicalStoreResource
        def validate!(resource_indicators, **)
          canonical = Array.wrap(resource_indicators).map { |indicator| Spree::Api::Oauth.store_address_of(indicator) || indicator }

          super(canonical, **)
        end
      end

      # The answer to a consent at a store, naming the store's storefront as
      # the server that gave it (RFC 9207) in place of this installation.
      class StoreCodeRequest < ::Doorkeeper::OAuth::CodeRequest
        class Response < ::Doorkeeper::OAuth::CodeResponse
          def initialize(*, issuer:, **)
            super(*, **)
            @issuer = issuer
          end

          private

          def iss_parameter
            { iss: @issuer }
          end
        end

        def initialize(pre_auth, resource_owner, issuer:)
          super(pre_auth, resource_owner)
          @issuer = issuer
        end

        def authorize
          answer = super
          Response.new(answer.pre_auth, answer.auth, response_on_fragment: answer.response_on_fragment, issuer: @issuer)
        end

        def deny
          pre_auth.error = ::Doorkeeper::Errors::AccessDenied
          ::Doorkeeper::OAuth::ErrorResponse.from_request(
            pre_auth, response_on_fragment: pre_auth.response_mode == 'fragment', issuer: @issuer
          )
        end
      end

      # RFC 8414 metadata of this installation's own server, for staff.
      class StaffServerMetadata < ::Doorkeeper::OAuth::MetadataResponse
        private

        def scopes_supported
          super - UCP_SCOPES
        end
      end

      # RFC 8414 metadata of a store's server, for customers. The storefront
      # serves it as its own, with these endpoints on its own domain.
      class StoreServerMetadata < ::Doorkeeper::OAuth::MetadataResponse
        def initialize(issuer)
          super(issuer, nil)
        end

        def body
          super.merge(authorization_response_iss_parameter_supported: true)
        end

        private

        def issuer
          @base_url
        end

        def authorization_endpoint
          "#{issuer}/account/authorize"
        end

        def token_endpoint
          "#{issuer}/oauth/token"
        end

        def revocation_endpoint
          "#{issuer}/oauth/revoke"
        end

        def introspection_endpoint
          nil
        end

        def scopes_supported
          UCP_SCOPES
        end

        # The consent page answers with an address to open, never a form post.
        def response_modes_supported
          %w[query]
        end

        def custom_metadata
          {}
        end
      end

      class << self
        # @param key [Symbol]
        # @param path [String] absolute path this resource answers on
        def register_resource(key, path)
          resources[key.to_sym] = path
        end

        # @deprecated Use {resource_identifier} for each key. Removed in 6.4.
        # @return [Array<String>] every resource identifier this installation
        #   serves
        def resource_identifiers(_origin = nil)
          Spree::Deprecation.warn('Spree::Api::Oauth.resource_identifiers is deprecated and will be removed in Spree 6.4. ' \
                                  'Use Spree::Api::Oauth.resource_identifier instead.')
          resources.keys.filter_map { |key| resource_identifier(key) }
        end

        # The resource's address, on the origin {answering_origin} picks.
        #
        # The store is the exception. Agents reach it through the storefront,
        # so its one address is the storefront's `/mcp`, whatever the request's
        # origin. A store with no storefront URL set has none: an allowed
        # origin or the store's own URL may not be the storefront.
        #
        # @param key [Symbol]
        # @param origin [String, nil] the request's origin
        # @return [String, nil] nil when the resource is unknown or no address
        #   is configured
        def resource_identifier(key, origin = nil)
          path = resources[key.to_sym]
          return store_address(Spree::Current.store) if path && key.to_sym == :store

          base = answering_origin(origin)
          "#{base}#{path}" if path && base
        end

        # The origin discovery documents and challenges name: the request's
        # when it is on the list ({application_origins}), and the configured
        # one otherwise. A request's Host header is chosen by its sender, so
        # an origin off the list is never echoed back.
        #
        # @param origin [String, nil]
        # @return [String, nil]
        def answering_origin(origin = nil)
          origins = application_origins
          requested = normalize_origin(origin)
          origins.include?(requested) ? requested : origins.first
        end

        # Whether a resource identifier names the resource +key+ at an address
        # this installation answers on.
        #
        # The whole address is compared, never the path alone: a client sent
        # to `https://attacker.example/api/v3/admin` would otherwise be handed
        # a token that the real API accepts, for the attacker's server to
        # replay. The path must match exactly, as the Admin API has always
        # compared it, so a token stays usable across a rollback. The store's
        # may end in a slash.
        #
        # @param key [Symbol]
        # @param indicator [String]
        # @return [Boolean]
        def resource_matches?(key, indicator)
          path = resources[key.to_sym]
          return false if path.nil?

          if key.to_sym == :store
            address = store_address_of(indicator)
            return address.present? && address == store_address(Spree::Current.store)
          end

          uri = URI.parse(indicator.to_s)
          return false if uri.query || uri.fragment || uri.userinfo

          uri.path == path && application_origins.include?(normalize_origin(indicator))
        rescue URI::InvalidURIError
          false
        end

        # Whether a token was issued for the resource +key+.
        #
        # @param token [Spree::OauthAccessToken]
        # @param key [Symbol]
        # @return [Boolean]
        def audience_matches?(token, key)
          if key.to_sym == :store
            address = store_address(token.store)
            return address.present? && token.resource.to_s.split.include?(address)
          end

          token.resource.to_s.split.any? { |indicator| resource_matches?(key, indicator) }
        end

        # @return [Doorkeeper::Errors::InvalidGrant]
        def invalid_grant
          ::Doorkeeper::Errors::InvalidGrant.new(::Doorkeeper::OAuth::ErrorResponse.new(name: :invalid_grant))
        end

        # Every origin this installation answers on: the configured one
        # ({application_origin}) first, then those the host app adds for a
        # tunnel, a proxy or a custom domain (`Spree::Api::Config.oauth_additional_origins`).
        # Never the request's own Host header.
        #
        # @return [Array<String>] normalized origins
        def application_origins
          [application_origin, *(additional_origins - invalid_additional_origins)].filter_map { |origin| normalize_origin(origin) }.uniq
        end

        # Additional origins that are not an origin a client can be pointed
        # at, such as a bare host or one with a path. They are left off the
        # list, and a warning at boot says so.
        #
        # @return [Array<String>]
        def invalid_additional_origins
          additional_origins.reject do |origin|
            uri = URI.parse(origin)
            normalize_origin(origin) && ['', '/'].include?(uri.path) && !uri.query && !uri.fragment && !uri.userinfo
          rescue URI::InvalidURIError
            false
          end
        end

        def warn_about_invalid_additional_origins!
          invalid = invalid_additional_origins
          return if invalid.empty?

          Rails.logger.warn('[Spree] Ignoring OAuth additional origins that are not an origin ' \
                            "such as https://admin.example.com: #{invalid.join(', ')}")
        end

        # @return [Array<String>]
        def additional_origins
          Array(Spree::Api::Config[:oauth_additional_origins]).map { |origin| origin.to_s.strip }.reject(&:empty?)
        end

        # Scheme, host and port, lowercased and without the scheme's default
        # port, the way clients compare them.
        #
        # @param value [String, nil] a URL or an origin
        # @return [String, nil]
        def normalize_origin(value)
          uri = URI.parse(value.to_s.strip)
          return unless %w[http https].include?(uri.scheme&.downcase) && uri.host.present?

          scheme = uri.scheme.downcase
          port = uri.port == uri.default_port ? '' : ":#{uri.port}"
          "#{scheme}://#{uri.host.downcase}#{port}"
        rescue URI::InvalidURIError
          nil
        end

        # Where this application answers, from the URL options a deployment
        # already has to set for mailer links to work.
        #
        # @return [String]
        def application_origin
          options = Rails.application.routes.default_url_options.to_h.symbolize_keys.slice(:host, :protocol, :port)
          return '' if options[:host].blank?

          # Built by Rails exactly as its URL helpers build it: no protocol
          # means https under `force_ssl`, a port in the host or the options
          # is read once, and the scheme's own port is left out. A client
          # compares origins character for character, so the protocol is
          # lowercased first.
          options[:protocol] = options[:protocol].to_s.downcase if options[:protocol].present?
          ActionDispatch::Http::URL.full_url_for(options.merge(path: ''))
        end

        # RFC 9207: names this server in every authorization response, so a
        # client connected to several servers can tell which one answered.
        # Without it, Codex derives a callback path per server, which never
        # matches the loopback callback a store registered.
        #
        # Taken from configuration rather than from a request, whose Host
        # header the sender chooses. Runs once host initializers have set the
        # URL options, and leaves alone any issuer a host's own
        # `doorkeeper.rb` set — `issuer nil` included, to opt out.
        def assign_default_issuer!
          return if ::Doorkeeper.config.instance_variable_defined?(:@issuer)

          origin = application_origin
          ::Doorkeeper.config.instance_variable_set(:@issuer, origin) if origin.present?
        end

        # Doorkeeper reads the catalog live through {LiveScopes}. This only
        # drops the `scopes` value Doorkeeper memoizes on a configuration
        # that was read before the prepend.
        def refresh_scopes!
          config = ::Doorkeeper.config
          config.remove_instance_variable(:@scopes) if config.instance_variable_defined?(:@scopes)
        end

        # The one address agents know a store by: its storefront's `/mcp`.
        #
        # @param store [Spree::Store, nil]
        # @return [String, nil] nil for a store with no storefront URL set
        def store_address(store)
          origin = normalize_origin(store&.preferred_storefront_url)
          "#{origin}#{STORE_PATH}" if origin
        end

        # The store address an indicator spells, in the one form
        # {store_address} writes. Says nothing about whether a store has it.
        #
        # @param indicator [String]
        # @return [String, nil]
        def store_address_of(indicator)
          uri = URI.parse(indicator.to_s)
          return if uri.query || uri.fragment || uri.userinfo || uri.path.to_s.chomp('/') != STORE_PATH

          origin = normalize_origin(indicator)
          "#{origin}#{STORE_PATH}" if origin
        rescue URI::InvalidURIError
          nil
        end

        # The authorization server customers' agents know a store by: its
        # storefront, which hands token requests on to the Store API.
        #
        # @param store [Spree::Store, nil]
        # @return [String, nil] nil for a store with no storefront URL set
        def store_issuer(store)
          store_address(store)&.delete_suffix(STORE_PATH)
        end

        # Whether a code or a token is for a customer's account, at any store.
        #
        # @param credential [Spree::OauthAccessGrant, Spree::OauthAccessToken, nil]
        # @return [Boolean]
        def customer_credential?(credential)
          credential.present? && credential.resource.to_s.split.any? { |indicator| store_address_of(indicator) }
        end

        # The code or refresh token a token request presents.
        #
        # @param params [ActionController::Parameters]
        # @return [Spree::OauthAccessGrant, Spree::OauthAccessToken, nil]
        # @raise [Doorkeeper::Errors::InvalidRequest] for a PKCE verifier sent
        #   as a list or a map, which Doorkeeper would fail on
        def presented_credential(params)
          unless params[:code_verifier].nil? || params[:code_verifier].is_a?(String)
            raise ::Doorkeeper::Errors::InvalidRequest, ::Doorkeeper::OAuth::InvalidRequestResponse.new(reason: :unknown)
          end

          case params[:grant_type]
          when 'authorization_code' then Spree::OauthAccessGrant.by_token(params[:code].to_s)
          when 'refresh_token' then Spree::OauthAccessToken.by_refresh_token(params[:refresh_token].to_s)
          end
        end

        # Scopes that govern credentials rather than commerce, and so are
        # never offered to a delegated client.
        #
        # Granting an agent `write_oauth_applications` would let it connect another
        # agent; `write_api_keys` would let it mint a key that outlives the
        # grant it was given. Neither is an escalation a merchant could
        # reasonably be asked to judge on a consent screen, and the tools
        # withhold the models anyway — so the scopes should not be offered in
        # the first place, rather than offered and quietly inert.
        CREDENTIAL_SCOPES = %w[oauth_applications api_keys integrations webhooks staff].freeze

        # @return [Array<String>]
        def staff_scope_keys
          Spree.permissions.grantable_keys(Spree::PermissionConfiguration::STAFF_AUDIENCE).
            reject { |key| CREDENTIAL_SCOPES.any? { |scope| key.to_s.end_with?("_#{scope}") } }
        end

        # Whether every requested audience names a resource this application
        # actually serves, at an address it answers on (see
        # {resource_matches?}).
        #
        # @param requested [Array<String>] the `resource` values asked for
        # @return [Boolean]
        def indicators_valid?(requested, _client = nil)
          return false if requested.blank?

          requested.all? do |indicator|
            resources.keys.any? { |key| resource_matches?(key, indicator) }
          end
        end

        def configure!
          ::Doorkeeper::Config.prepend(LiveScopes) unless ::Doorkeeper::Config.include?(LiveScopes)
          ::Doorkeeper::OAuth::ResourceIndicatorValidator.singleton_class.prepend(CanonicalStoreResource)

          ::Doorkeeper::OAuth::AuthorizationCodeRequest.prepend(ExchangeWithinStore)

          ::Doorkeeper.configure do
            orm :active_record

            application_class 'Spree::OauthApplication'
            access_grant_class 'Spree::OauthAccessGrant'
            access_token_class 'Spree::OauthAccessToken'

            # Consent is Spree's own, at
            # `Spree::Api::V3::Admin::Oauth::AuthorizationsController`, and
            # Doorkeeper's authorization controllers are not mounted — so
            # this is only reached if a host app mounts them. Failing loudly
            # beats a NoMethodError inside a before_action, which
            # `handle_auth_errors :raise` would turn into a 500 on an
            # authorization endpoint.
            resource_owner_authenticator do
              raise "Doorkeeper's own consent screens are not mounted in Spree. " \
                    'Consent is served by the Admin API at /api/v3/admin/oauth/authorize.'
            end

            # An admin user today, a customer when a storefront client needs
            # one — recorded polymorphically so either can own a grant.
            use_polymorphic_resource_owner

            # Authorization code only. A password grant asks a client to
            # handle someone's password, and client credentials identify no
            # person, so neither belongs on a surface whose authority is a
            # user's own permissions.
            grant_flows %w[authorization_code]

            # Mandatory, not merely supported: these are public clients, and
            # without PKCE an intercepted code is enough to obtain a token.
            force_pkce
            # S256 only — `plain` is in the gem's defaults and protects
            # nothing against an intercepted code.
            pkce_code_challenge_methods %w[S256]

            # A redirect URI is where authorization codes are delivered, so a
            # plain-http one hands them to anyone on the path — except a
            # loopback or `localhost` one, which never leaves the machine. A
            # terminal client listens on a local port and has no certificate
            # for it. RFC 8252 §7.3 recommends the IP literal, but Claude Code
            # only sends `localhost`, so refusing it would lock Claude Code
            # out entirely.
            #
            # Passed as a callable so the exemption is per URI rather than
            # per environment: everything else still has to be https.
            force_ssl_in_redirect_uri do |uri|
              next false if Rails.env.development?

              !Spree::Api::Oauth.local_redirect_uri?(uri)
            end

            # An assistant may use the https address of its metadata document
            # as its client id, so nobody has to register it. Such a client is
            # public: `private_key_jwt` is not offered.
            use_client_id_metadata_documents

            # RFC 8707. Registering the validator is what binds an audience
            # into the token; left nil, the `resource` parameter is ignored
            # and a token minted for another service would be accepted.
            resource_indicator_validator(lambda do |requested, _client|
              Spree::Api::Oauth.indicators_valid?(requested)
            end)

            # Spree's own permission catalog is the scope vocabulary, so a
            # grant carries the same keys an API key would and the tool
            # registry needs no translation. Not set here: {LiveScopes}
            # reads it from the catalog on every request.

            use_refresh_token
            # One live token per authorization, so re-consenting does not
            # leave the previous one usable.
            revoke_previous_authorization_code_token
            # Copied from the grant to its token and on to each refreshed one.
            custom_access_token_attributes [:store_id]
            # No `fallback: :plain`: every token this server writes is
            # hashed, so a plaintext lookup could never match and keeping
            # the path alive only invites a future migration to rely on it.
            hash_token_secrets
            access_token_expires_in 2.hours
            # Refresh rotation with replay detection comes from the
            # `previous_refresh_token` column the migration adds — Doorkeeper
            # enables it by the column's presence, not by a setting.

            api_only
            handle_auth_errors :raise
            # Never from a query parameter: the spec forbids it, and a URL
            # reaches logs and proxies.
            access_token_methods :from_bearer_authorization
          end
        end
      end
    end
  end
end
