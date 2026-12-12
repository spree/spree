---
"@spree/seller-sdk": patch
---

A request retried with the same idempotency key while an earlier attempt is still running on the server gets a `409` with `Retry-After` (`idempotency_key_in_progress`). The client now retries it after that interval, so the retry returns the earlier attempt's response instead of failing. Other `409` responses are still not retried.
