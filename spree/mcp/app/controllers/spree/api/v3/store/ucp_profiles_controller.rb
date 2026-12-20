module Spree
  module Api
    module V3
      module Store
        # The store's Universal Commerce Protocol profile:
        # `GET /api/v3/store/ucp_profile`.
        #
        # What an agent reads at a store's `/.well-known/ucp` to find the
        # shopping endpoint and what it can do there. The storefront serves
        # this document at that path on its own domain. The endpoint it names
        # is the storefront's own `/mcp`, which forwards to the store MCP
        # endpoint, so it carries no key and never the API's address.
        #
        # See docs/plans/6.2-store-mcp-and-ucp.md.
        class UcpProfilesController < Store::BaseController
          include ServerSideKeyOnly

          # Discovery happens before anyone signs in.
          allow_guest_storefront_access!

          def show
            storefront_url = current_store.preferred_storefront_url.presence
            if storefront_url.nil?
              return render_error(
                code: ERROR_CODES[:record_not_found],
                message: 'This store has no storefront URL, so it has no endpoint for agents. Agents reach a store ' \
                         'at /mcp on its storefront: set its address under Settings, Storefront.',
                status: :not_found
              )
            end

            render json: Spree::AgentTools::Shopping::Ucp.profile(endpoint: "#{storefront_url}/mcp")
          end
        end
      end
    end
  end
end
