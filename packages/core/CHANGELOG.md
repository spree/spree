# @spree/core

## 6.1.1

Released with Spree 6.1.1, with no changes of its own.

## 6.1.0

### Minor Changes

- [#15471](https://github.com/spree/spree/pull/15471) [`024c1fb`](https://github.com/spree/spree/commit/024c1fbe5ed30f3db3f7aa3f86fb4a7b273be2d6) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added the card check code tables: what each address (AVS) and security code (CVV) result a gateway reports means, with `avsCodeParts`, `cvvCodeOutcome` and `normalizeCardCheckCode` to read one. The dashboard's payment sheet now uses them, so any client can explain a payment's checks the same way.

- [#15563](https://github.com/spree/spree/pull/15563) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The money helpers that take a currency (`decimalPlaces`, `sumMoney`, `subtractMoney`, `multiplyMoney`, `formatMoney`, `percentOf` and `prorateMoney`) take a `CurrencyCode`. Passing a plain string still works, through a deprecated signature that is removed in 6.6.
  
  Added `CodeInput<Code>`: a code from one of the lists, or any other string. It is the type for a code a caller passes in, so editors suggest the codes and a value read at run time is accepted as it is.

- [#15566](https://github.com/spree/spree/pull/15566) [`c1483ab`](https://github.com/spree/spree/commit/c1483ab5916eee163ca63018c999b20923f35baf) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added `CART_STATUSES` and the `CartStatus` type: `active` and `abandoned`.

- [#15442](https://github.com/spree/spree/pull/15442) [`e248be3`](https://github.com/spree/spree/commit/e248be3a7adcf5f5782bf88ae697d1b354ee24c2) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Adds `PAYMENT_FAILURE_KINDS` and the `PaymentFailureKind` type: every reason a payment can record for a failed authorization or charge.

- [#15559](https://github.com/spree/spree/pull/15559) [`15d7de5`](https://github.com/spree/spree/commit/15d7de550a02d0e145f119fb4564ad1ba9aa549c) Thanks [@mad-eel](https://github.com/mad-eel)! - Adds `PAYMENT_FAILURE_CATEGORIES` and the `PaymentFailureCategory` type: the six categories a payment's failure reason belongs to.

- [#15369](https://github.com/spree/spree/pull/15369) [`161d98f`](https://github.com/spree/spree/commit/161d98fecb0dcecc003a956c5a558f3d9d434875) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added the `ProductMarketAvailability` type and its `PRODUCT_MARKET_AVAILABILITIES` list (`all`, `all_except`, `only`).

### Patch Changes

- [#15534](https://github.com/spree/spree/pull/15534) [`ba7a1e8`](https://github.com/spree/spree/commit/ba7a1e8bc28086439c806820317e550ac00a1b3c) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added `isMoneyInput(raw, locale, currency?)`, which says whether typed text reads as an amount at all. It refuses malformed grouping such as `1,234,56`, and with a currency it accepts that currency's code or lettered symbol (`12,50 zł`). `normalizeMoneyInput` returns `""` for `"abc"`, the same as a cleared field, so a client that reads a blank amount as "remove this price" checks `isMoneyInput` first.
  
  `normalizeMoneyInput` reads a lone comma as the decimal mark in a locale that neither groups nor decimals with it, so `3,80` under `de-CH` is `3.80` rather than `380`. A group separator followed by more or fewer than three digits is read as the decimal only up to the next mark, so `1'234,5` is no longer read as `1.2345`.

## 6.0.7

Released with Spree 6.0.7, with no changes of its own.

## 6.0.6

### Patch Changes

- [#15236](https://github.com/spree/spree/pull/15236) [`321d9f0`](https://github.com/spree/spree/commit/321d9f0b0d00e71e0354a686b1dcf2a95d99bd54) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `@spree/core` now ships its `CHANGELOG.md`, so what changed in the installed version can be read in `node_modules/@spree/core/`.

- [#15271](https://github.com/spree/spree/pull/15271) [`d6f8de8`](https://github.com/spree/spree/commit/d6f8de8207db74e72c0ea23d247f51745946a36a) Thanks [@mad-eel](https://github.com/mad-eel)! - Adds the `PAYMENT_CAPTURE_EVENT_STATUSES` and `REFUND_STATUSES` enums (`requested`, `completed`, `failed`) with their types, and `requested` to the payment statuses, for payments whose provider answers a capture, void or refund later.

## 6.0.5

Released with Spree 6.0.5, with no changes of its own.

## 6.0.4

Released with Spree 6.0.4, with no changes of its own.

## 6.0.3

### Patch Changes

- [#15087](https://github.com/spree/spree/pull/15087) [`5de3074`](https://github.com/spree/spree/commit/5de3074693359ad16623f9d522a6d5ab64d4b5f6) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added `randomUUID()`, which uses `crypto.randomUUID` where the browser provides it and falls back to `crypto.getRandomValues` elsewhere. Browsers only provide `crypto.randomUUID` on secure pages, so code that called it failed with "crypto.randomUUID is not a function" on a dashboard opened over plain HTTP at an address other than `localhost`. The SDKs and dashboards now use this function.

## 6.0.2

### Patch Changes

- [#15040](https://github.com/spree/spree/pull/15040) [`7416961`](https://github.com/spree/spree/commit/7416961c06767a0ab558b0f244b41eaaef831c3b) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The staff settings page shows each member's status (active, locked or deactivated) and when they were last active. A new "View details" action opens a sheet with when they joined, who invited them and their signed-in sessions, each with its browser, IP address and last use. The admin SDK types gain `status`, `last_active_at`, the `inviter` and `sessions` expands, and the `Session` and `AdminUserStatus` types; `@spree/dashboard-ui` adds `BrowserIcon`.

## 6.0.1

### Patch Changes

- [#15001](https://github.com/spree/spree/pull/15001) [`21dc28f`](https://github.com/spree/spree/commit/21dc28f68623bcd141a349b597b8b872fd57b9dd) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Typed the store's regional settings. The store's `default_country_code` is now `CountryCode`, its `admin_locale` is `LocaleCode` (send `null` to clear it), and its `timezone` — also on the seller profile — is the new `TimeZone` type, which suggests common IANA time zones while accepting any other. `TIME_ZONES` in `@spree/core` lists the suggested zones.

## 6.0.0

### Minor Changes

- [#14982](https://github.com/spree/spree/pull/14982) [`348c5bb`](https://github.com/spree/spree/commit/348c5bbeb94eb73dacbe3dbe10b8951eb469c553) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added `MaintenanceTaskRunStatus` and `MAINTENANCE_TASK_RUN_STATUSES`, the statuses a maintenance task run moves through.

## 6.0.0-rc.7

Released with Spree 6.0.0.rc7, with no changes of its own. From this release the version matches the version of the Spree gems.

## 0.3.0

### Minor Changes

- [#14970](https://github.com/spree/spree/pull/14970) [`fb8a9ce`](https://github.com/spree/spree/commit/fb8a9ce01e) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - A webhook endpoint's subscriptions must now be `*`, an event name, or a name with `*` in place of whole segments (`order.*`, `*.created`), with at most 200 entries of up to 100 characters each; the API's 422 names the rejected entries. `@spree/core` exports the rule as `WEBHOOK_EVENT_PATTERN`, `isWebhookEventPattern`, `WEBHOOK_SUBSCRIPTION_MAX_LENGTH` and `WEBHOOK_SUBSCRIPTIONS_MAX`, and the dashboard's webhook form checks it before saving, refusing an invalid custom event inline. `FieldError` no longer crashes on the sparse per-item error array react-hook-form produces.

## 0.2.0

### Minor Changes

- [#14944](https://github.com/spree/spree/pull/14944) [`a0e5b66`](https://github.com/spree/spree/commit/a0e5b66419569d1e91d3b1eaf180444b73c65cd1) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added every status, kind and other value list the Spree API returns to `@spree/core`, each as a list of its values (`PRODUCT_STATUSES`, `MEDIA_TYPES`, …) and a type (`ProductStatus`, `MediaType`, …) — open where extensions may add values, closed otherwise — plus `subsetOf` for picking the values an action accepts with each one checked at compile time. The SDKs re-export these types instead of each carrying its own copy, so their names and values are unchanged. The dashboards and the seller panel build their status filters and action checks from these lists, so a status added on the server shows up without a dashboard change. Value lists the SDKs used to spell out inline, such as a seller transfer's `kind`, now have names of their own; `MediaType`, `CollectionRuleMatchPolicy` and `CollectionSortOrder` in `@spree/admin-sdk`, and `ClaimResolution` in `@spree/dashboard-ui`, now come from the generated lists under the same names. A seller's `tax_remittance` and `payouts_schedule_interval`, a claim's `resolution`, a collection's `sort_order`, a shipping label's `format`, purchase order and stock transfer statuses, and tax and commission lines' `taxability_reason` are now typed with their lists instead of as plain strings.
