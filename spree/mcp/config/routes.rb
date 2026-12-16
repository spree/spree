Spree::Core::Engine.add_routes do
  namespace :api, defaults: { format: 'json' } do
    namespace :v3 do
      namespace :admin do
        # One JSON-RPC message per request. Drawn inside the admin namespace so
        # the endpoint inherits the Admin API's authentication, rate limiting
        # and security headers rather than reimplementing them.
        post 'mcp', to: 'mcp#create'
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
