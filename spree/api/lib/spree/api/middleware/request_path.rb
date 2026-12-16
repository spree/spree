module Spree
  module Api
    module Middleware
      module RequestPath
        private

        # The path as Spree's routes get it. The router adds a leading slash,
        # squeezes repeated ones and reads `%e2` as `%E2`, so `//api/…` is an
        # API request too, and it takes off the path the application mounts
        # Spree at.
        def request_path(env)
          env['spree.api.request_path'] ||= begin
            path = "/#{env['PATH_INFO']}".squeeze('/').gsub(/%\h\h/, &:upcase)
            path.include?('/api/') ? path_below_mount(path) : path
          end
        end

        # A mount is found by its path alone, dynamic segments included. Its
        # constraints are left out: weighing one means running it ahead of the
        # size limit, and one such as `format` reads the body to answer. So a
        # request the router goes on to give another route counts as well.
        def path_below_mount(path)
          Spree::Api.mount_routes.each do |route|
            match = route.path.to_regexp.match(path) or next
            below = "/#{match.post_match}".squeeze('/')
            return below if below.start_with?('/api/')
          end
          path
        end
      end
    end
  end
end
