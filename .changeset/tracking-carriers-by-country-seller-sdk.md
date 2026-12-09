---
"@spree/seller-sdk": minor
---

`client.trackingCarriers.list()` now returns a `country` on each carrier: the ISO 3166-1 alpha-2 code of the one country its tracking site serves, or `null` when the link works everywhere. A brand with a separate site per country, such as InPost, DPD or GLS, is listed once per country under the same `name`, so show the country beside the name when two entries share one.
