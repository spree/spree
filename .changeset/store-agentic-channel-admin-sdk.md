---
"@spree/admin-sdk": minor
---

Added `agentic_channel_id` to the `Store` type and to the `store.update()` params, and `agentic_channel` as an expandable association. It names the channel orders from shoppers' AI agents land in.

Added `create_publishable_api_key` to the `channels.create()` params: it also creates a publishable API key bound to the new channel.
