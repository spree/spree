require 'spree_core'
require 'spree_api'
require 'mcp'

require 'spree/mcp/resource_dispatch'
require 'spree/mcp/exports'
require 'spree/mcp/documents'
require 'spree/mcp/observability'
require 'spree/mcp/rate_limit'
require 'spree/mcp/tool_adapter'
require 'spree/mcp/server'
require 'spree/mcp/engine'

module Spree
  # Model Context Protocol servers for the Spree back office and, read-only,
  # for shoppers.
  #
  # A thin protocol adapter over {Spree.admin_agent_tools}: the tools, their schemas
  # and the permissions gating them all live in `spree_core`, so this gem adds
  # a transport and nothing else. Optional — an installation that does not
  # want an MCP endpoint simply does not load it.
  #
  # Shoppers' agents are served by the @spree/mcp package, which the
  # storefront mounts at /mcp (docs/plans/6.2-store-mcp-and-ucp.md).
  #
  # See docs/plans/6.0-mcp-server.md.
  module Mcp
  end
end
