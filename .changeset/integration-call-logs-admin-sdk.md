---
"@spree/admin-sdk": minor
---

Added `integrations.logs.list(id, params)`, which lists the calls an integration recorded to its third-party service, newest first, and `integrations.logs.get(id, logId)`, which returns one call with its request and response, for a caller who also holds the permission those bodies need (`read_orders` by default). Integration types carry `call_log`, which says whether an integration records calls, and a single integration fetched with `integrations.get(id)` carries `call_log_count` and `failed_call_log_count`.
