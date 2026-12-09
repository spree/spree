module Spree
  module Api
    module V3
      # Endpoints that set or redeem the dashboard session cookie (login,
      # refresh, logout, invitation acceptance, password reset, first-run
      # setup) answer a browser only on the API's own origin or on one of the
      # store's allowed origins. Each controller names its actions with
      # `verify_request_origin_on`.
      #
      # The host app's CORS rule normally stops other pages from reading the
      # answer, but this check does not depend on it: a permissive rule would
      # otherwise let any page trade a signed-in user's cookie for an access
      # token. A request no browser made carries no Origin and no Fetch
      # Metadata, and cannot hold anyone's cookie, so it passes.
      #
      # A browser's own `Sec-Fetch-Site: same-origin` is trusted before the
      # Origin header, so a dashboard reaching the API through a proxy on its
      # own origin keeps working: the browser sees one origin, while Rails sees
      # the proxy's target host. The API's own origin is compared only for a
      # browser that sends no Fetch Metadata: `request.base_url` follows the
      # `X-Forwarded-Host` and `X-Forwarded-Proto` headers, which a page can
      # set on its own request.
      module TrustedOrigin
        extend ActiveSupport::Concern

        class_methods do
          # @param actions [Array<Symbol>] the actions that set or redeem the cookie
          def verify_request_origin_on(*actions)
            before_action :verify_request_origin!, only: actions
          end
        end

        private

        def verify_request_origin!
          fetch_site = request.headers['Sec-Fetch-Site']
          return if fetch_site == 'same-origin'

          origin = request.headers['Origin']
          return if origin.blank? && fetch_site.blank?
          return if origin.present? && ((fetch_site.blank? && same_origin?(origin)) || current_store&.allowed_origin?(origin))

          render_error(
            code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:access_denied],
            message: 'This origin is not allowed to sign in',
            status: :forbidden
          )
        end

        def same_origin?(origin)
          candidate = Spree::AllowedOrigin.parse_origin(origin)
          candidate.present? && candidate == Spree::AllowedOrigin.parse_origin(request.base_url)
        end
      end
    end
  end
end
