---
"@spree/seller-sdk": patch
---

Passing `per_page`, `include` or `includes` to a list call, or `orderToken` or `bearerToken` as a request option, is now a type error with a note naming the replacement (`limit`, `expand`, `token`), and logs one warning when passed from untyped code. These names come from API v2; before, a list param was sent as a filter and a request option was dropped without a word.
