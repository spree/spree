---
"@spree/mcp": minor
---

New package: Spree's MCP servers, starting with the store server for shoppers' AI agents at `@spree/mcp/store`. A storefront mounts `createStoreMcpHandler({ client, getCallerAddress })` at `POST /mcp` and answers `/.well-known/ucp` with `serveUcpProfile({ client })`. It offers the Universal Commerce Protocol catalog tools (`search_catalog`, `lookup_catalog`, `get_product`) and Spree's read tools for categories, collections, product filters, the store, policies, markets and delivery methods, all over the Store API with the storefront's server-side publishable key. `search_catalog` sorts (newest, best selling, by price or name) and lists a collection's products. A host adds, leaves out or replaces tools with `defineStoreTool` and `defaultStoreTools`. It replaces the store MCP endpoint that `spree_mcp` served from Rails.
