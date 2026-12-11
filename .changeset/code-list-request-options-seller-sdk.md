---
"@spree/seller-sdk": minor
---

The `locale`, `currency` and `country` options, on the client and on each request, are typed with the code lists from `@spree/core` (`LocaleCode`, `CurrencyCode`, `CountryCode`) where they took any `string`. A literal such as `"en"` or `"USD"` needs no change. A value read from a URL, a cookie or an environment variable is a `string` and is now a type error: narrow it once where it enters your code, for example `locale as LocaleCode` after checking it against the locales your store offers. Nothing changes at run time.
