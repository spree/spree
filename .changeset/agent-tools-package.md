---
"@spree/agent-tools": minor
---

New package: the store MCP server for shoppers' AI agents. A storefront mounts `createAgentToolsHandler({ client, getCallerAddress, channel? })` at `POST /mcp` and serves `buildUcpProfile({ client })` at `/.well-known/ucp`. It offers the Universal Commerce Protocol catalog tools (`search_catalog`, `lookup_catalog`, `get_product`) and Spree's read tools for categories, collections, product filters, the store, policies, markets and delivery methods, all over the Store API with the storefront's server-side publishable key. It replaces the store MCP endpoint that `spree_mcp` served from Rails.
