module Spree
  module Api
    module V3
      module Admin
        # One call an integration made to its service, as it recorded it. The
        # bodies come only with a single call, so a page of calls stays small.
        class IntegrationLogSerializer < V3::BaseSerializer
          typelize operation: [:string, comment: 'What the integration called, in its own words'],
                   status: [:number, nullable: true, comment: 'The HTTP status answered; null when nothing answered'],
                   error: [:string, nullable: true, comment: 'What failed: the network error when nothing answered, or a refusal in an answer'],
                   duration_ms: :number,
                   request: ['unknown', optional: true, comment: 'The body sent; only when one call is fetched'],
                   response: ['unknown', optional: true, comment: 'The body received; only when one call is fetched']

          attributes :operation, :status, :error, :duration_ms,
                     created_at: :iso8601

          attributes :request, :response, if: proc { params[:with_bodies] }
        end
      end
    end
  end
end
