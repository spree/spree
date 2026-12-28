Spree::Core::Engine.add_routes do
  namespace :api, defaults: { format: 'json' } do
    namespace :v3 do
      namespace :admin do
        # One JSON-RPC message per request. Drawn inside the admin namespace so
        # the endpoint inherits the Admin API's authentication, rate limiting
        # and security headers rather than reimplementing them. GET and DELETE
        # are for older clients, which ask for a stream and end their session:
        # the transport tells them there is neither, where a 404 would say
        # there is no server.
        match 'mcp', to: 'mcp#create', via: %i[get post delete]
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
