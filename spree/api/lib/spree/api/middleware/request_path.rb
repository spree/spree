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
            path.delete_prefix(mount_path(path).to_s)
          end
        end

        # The application's routes are looked through only for a path that
        # could be an API path below a mount.
        def mount_path(path)
          return unless path.include?('/api/') && !path.start_with?('/api/')

          Spree::Api.mounts.map(&:first).find { |mount| path.start_with?("#{mount}/api/") }
        end
      end
    end
  end
end
