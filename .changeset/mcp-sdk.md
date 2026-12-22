---
"@spree/sdk": minor
---

Added what a server-side caller needs to pass Store API limits on. A request takes a `signal`, such as `AbortSignal.timeout(15_000)`, to give up on a slow call. `SpreeError` carries the response's `headers`, so a `429`'s `Retry-After` can be read. A client says whether it retries in `client.retryEnabled`. `policies.list()` and `deliveryMethods.list()` take `page` and `limit`, and both answer with paging metadata. `policies.list(options)` with request options alone still works and is deprecated, to be removed in 6.5: pass `policies.list({}, options)`. The store record has `storefront_url` and `server_side_key`. `products.list({ ids })` reads up to 100 products at once by product ID, variant ID or slug, in the order asked.
