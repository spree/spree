---
"@spree/admin-sdk": minor
---

Added `integrations.logs.list(id, params)`, which lists the calls an integration recorded to its third-party service, newest first, and `integrations.logs.get(id, logId)`, which returns one call with its request and response. Integration types carry `call_log`, which says whether an integration records calls, and integrations carry `call_log_count` and `failed_call_log_count`.
