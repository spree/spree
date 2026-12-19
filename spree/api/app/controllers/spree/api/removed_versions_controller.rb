module Spree
  module Api
    # Answers requests to an API version Spree no longer serves.
    #
    # Spree 6 serves API v3 only, and clients, tutorials and coding agents
    # written for Spree 4 and 5 still call /api/v1 and /api/v2. A bare 404
    # reads as a wrong path or a missing record. This says the version is gone
    # and names what replaced it.
    #
    # It inherits the API v3 base controller for its error format, response
    # headers and rate limit. It asks for no credentials: a client calling a
    # removed version has none that API v3 would accept.
    class RemovedVersionsController < Spree::Api::V3::BaseController
      def show
        render_error(
          code: ERROR_CODES[:api_version_removed],
          message: I18n.t('spree.api.errors.api_version_removed', version: params[:removed_version]),
          status: :gone
        )
      end
    end
  end
end
