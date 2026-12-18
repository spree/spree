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
          super + Spree::Api::Oauth.staff_scope_keys
        end

        def scopes
          default_scopes + optional_scopes
        end
      end

      class << self
        # @param key [Symbol]
        # @param path [String] absolute path this resource answers on
        def register_resource(key, path)
          resources[key.to_sym] = path
        end

        # The resource a client should be told about, on the origin it used
        # when that origin is one this installation answers on, and on the
        # configured origin otherwise. A request's own host is chosen by its
        # sender, so it never becomes part of an identifier unchecked.
        #
        # @param key [Symbol]
        # @param origin [String, nil] scheme and host the client used
        # @return [String, nil] nil when the resource is unknown or no origin
        #   is configured
        def resource_identifier(key, origin = nil)
          path = resources[key.to_sym]
          return if path.nil?

          base = normalize_origin(origin)
          base = trusted_origins.first unless trusted_origins.include?(base)
          "#{base}#{path}" if base
        end

        # Every origin a resource identifier may name: the application's own,
        # from its URL options, and any the host app adds for a custom domain,
        # a tunnel or a proxy (`Spree::Api::Config[:oauth_resource_origins]`).
        # An added host with no scheme, written the way `SPREE_HOST` is, means
        # https.
        #
        # @return [Array<String>]
        def trusted_origins
          added = Array.wrap(Spree::Api::Config[:oauth_resource_origins]).map do |origin|
            origin.to_s.include?('://') ? origin : "https://#{origin.to_s.strip}"
          end

          [application_origin, *added].filter_map { |origin| normalize_origin(origin) }.uniq
        end

        # Whether a resource identifier names the resource +key+ on an origin
        # this installation answers on.
        #
        # The whole address is compared, never the path alone: a client sent
        # to `https://attacker.example/api/v3/admin` would otherwise be handed
        # a token that the real API accepts, for the attacker's server to
        # replay. The path must match exactly, as the Admin API has always
        # compared it, so a token stays usable across a rollback.
        #
        # @param key [Symbol]
        # @param indicator [String]
        # @return [Boolean]
        def resource_matches?(key, indicator)
          path = resources[key.to_sym]
          return false if path.nil?

          uri = URI.parse(indicator.to_s)
          return false if uri.query || uri.fragment || uri.userinfo

          trusted_origins.include?(normalize_origin(indicator)) && uri.path == path
        rescue URI::InvalidURIError
          false
        end

        # Whether a token was issued for the resource +key+.
        #
        # @param token [Spree::OauthAccessToken]
        # @param key [Symbol]
        # @return [Boolean]
        def audience_matches?(token, key)
          token.resource.to_s.split.any? { |indicator| resource_matches?(key, indicator) }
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

          origin = trusted_origins.first
          ::Doorkeeper.config.instance_variable_set(:@issuer, origin) if origin.present?
        end

        # Doorkeeper reads the catalog live through {LiveScopes}. This only
        # drops the `scopes` value Doorkeeper memoizes on a configuration
        # that was read before the prepend.
        def refresh_scopes!
          config = ::Doorkeeper.config
          config.remove_instance_variable(:@scopes) if config.instance_variable_defined?(:@scopes)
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
