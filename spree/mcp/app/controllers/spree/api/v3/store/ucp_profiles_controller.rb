module Spree
  module Api
    module V3
      module Store
        # The store's Universal Commerce Protocol profile:
        # `GET /api/v3/store/ucp_profile`.
        #
        # What an agent reads at a store's `/.well-known/ucp` to find the
        # shopping endpoint and what it can do there. The storefront serves
        # this document at that path on its own domain, reading it with its
        # own key, so the endpoint's address carries the store's Agentic key
        # and never the caller's: a storefront's key is usually server-side,
        # and a server-side key is never published.
        #
        # See docs/plans/6.2-store-mcp-and-ucp.md.
        class UcpProfilesController < Store::BaseController
          # Discovery happens before anyone signs in.
          allow_guest_storefront_access!

          def show
            # A key bound to an inactive channel is refused, so it is not published.
            agentic_key = current_store.agentic_api_key if current_store.agentic_channel&.active?
            unless agentic_key
              return render_error(
                code: ERROR_CODES[:record_not_found],
                message: 'This store has no key for agents. Create one on the Agentic Shopping page in the dashboard.',
                status: :not_found
              )
            end

            # On the store's own address, never the caller's: a storefront
            # often reaches the API over an internal one no agent can.
            endpoint = "#{current_store.formatted_url}#{spree.api_v3_store_mcp_with_key_path(publishable_key: agentic_key.token)}"
            render json: Spree::AgentTools::Shopping::Ucp.profile(endpoint: endpoint)
          end
        end
      end
    end
  end
end
