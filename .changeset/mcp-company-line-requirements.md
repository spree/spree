---
"@spree/mcp": patch
---

A checkout now tells an agent when an item is outside the buyer's catalogs (`item_unavailable`) or in a quantity their terms do not allow (`quantity_rule_violated`), as errors the agent can fix by changing `line_items`.
