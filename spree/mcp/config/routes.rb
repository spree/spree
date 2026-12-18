Spree::Core::Engine.add_routes do
  namespace :api, defaults: { format: 'json' } do
    namespace :v3 do
      namespace :admin do
        # One JSON-RPC message per request. Drawn inside the admin namespace so
        # the endpoint inherits the Admin API's authentication, rate limiting
        # and security headers rather than reimplementing them.
        post 'mcp', to: 'mcp#create'
      end

      namespace :store do
        # The shopper's server, inside the Store API for the same reason.
        post 'mcp', to: 'mcp#create'

        # Where an agent finds that server: the store's UCP profile, which the
        # storefront serves at /.well-known/ucp.
        get 'ucp_profile', to: 'ucp_profiles#show'

        # The same server for a client that can be given only a URL, such as
        # a chat app's custom connector: the publishable key is the last path
        # segment. Any segment reaches the controller, so a malformed one is
        # refused with a reason rather than a 404.
        post 'mcp/:publishable_key', to: 'mcp#create', as: :mcp_with_key, format: false, constraints: { publishable_key: %r{[^/]+} }

        # The transport lets a client open a server-to-client stream with GET
        # and end a session with DELETE. This server offers neither, which the
        # transport says is answered with 405.
        match 'mcp(/:publishable_key)', via: %i[get delete], format: false, constraints: { publishable_key: %r{[^/]+} },
                                        to: proc { [405, { 'allow' => 'POST' }, []] }
      end
    end
  end

  # RFC 9728 discovery at the address a client derives from the MCP URL:
  # Claude Code's sign-in reads only this, never the 401's pointer. The
  # document names the Admin API, a parent of this URL, because one audience
  # serves both. Only correct with Spree mounted at '/': a client looks at
  # the host root, and the audience path carries no mount prefix.
  get '/.well-known/oauth-protected-resource/api/v3/admin/mcp',
      to: 'api/v3/oauth/metadata#show',
      defaults: { resource_key: 'admin', format: 'json' },
      format: false
end
