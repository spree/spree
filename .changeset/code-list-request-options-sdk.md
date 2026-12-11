---
"@spree/sdk": minor
---

The `locale`, `currency` and `country` options, on the client and on each request, now suggest the codes from `@spree/core` (`LocaleCode`, `CurrencyCode`, `CountryCode`) in your editor. They still accept any string, so a value read from a URL, a cookie or an environment variable needs no change. The new `CodeInput` type names that: a code from the list, or any other string. `client.countries.get`, `client.markets.countries.get` and `client.markets.resolve` take the country the same way.

`setLocale`, `setCurrency` and `setCountry` take the code type. Passing a plain string still works, through a deprecated signature that is removed in 6.6.
