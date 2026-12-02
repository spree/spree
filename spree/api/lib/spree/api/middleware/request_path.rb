module Spree
  module Api
    module Middleware
      module RequestPath
        private

        # The path as Spree's routes get it. The router adds a leading slash
        # and squeezes repeated ones, so `//api/…` is an API request too, and
        # it takes off the path the application mounts Spree at.
        def request_path(env)
          env['spree.api.request_path'] ||= begin
            path = "/#{env['PATH_INFO']}".squeeze('/')
            path.include?('/api/') ? path_below_mount(path, env) : path
          end
        end

        # Matched the way the router matches a mount, so a dynamic segment in
        # its path and a host it is limited to count here too.
        def path_below_mount(path, env)
          request = ActionDispatch::Request.new(env)

          Spree::Api.mount_routes.each do |route|
            match = route.path.to_regexp.match(path)
            next unless match && route.matches?(request)

            below = "/#{match.post_match}".squeeze('/')
            return below if below.start_with?('/api/')
          end
          path
        end
      end
    end
  end
end
