---
"@spree/admin-sdk": minor
---

Added `follow_default_channel` to the `Channel` type and to the `channels.create()` and `channels.update()` params. While it is on, a product published on the default channel is published on that channel too, with the same dates.

Added `agentic_channel_id` to the `Store` type and to the `store.update()` params, and `agentic_channel` as an expandable association. It names the channel orders from shoppers' AI agents land in.
