# @spree/dashboard-core

## 6.1.1

### Patch Changes

- [#15598](https://github.com/spree/spree/pull/15598) [`772f420`](https://github.com/spree/spree/commit/772f420c74e25aa0e25515d4bcbf65681ab4e99d) Thanks [@coneybeare](https://github.com/coneybeare)! - `dashboardUrl(path)` keeps the base path when it is written without the trailing slash, such as `VITE_BASE_PATH=/dashboard`. Vite passes that base through as written, and the emailed links lost the sub-path again.

- [#15597](https://github.com/spree/spree/pull/15597) [`39218b0`](https://github.com/spree/spree/commit/39218b0109a4877d58ba407a3e99e3588eb12858) Thanks [@coneybeare](https://github.com/coneybeare)! - Added `dashboardUrl(path)`, the absolute URL of a dashboard page, resolved against Vite's base path as the router is. The import-done email's link back to an import now uses it, so it keeps the base path of a dashboard served under a sub-path, such as `/dashboard/`.

- [#15585](https://github.com/spree/spree/pull/15585) [`a4879b7`](https://github.com/spree/spree/commit/a4879b738616a954e56185d37fa08fb3eebd065a) - `TagCombobox` takes an optional `id` for its text input, so a label's `htmlFor` can point at it.

- [#15611](https://github.com/spree/spree/pull/15611) [`1a51dcb`](https://github.com/spree/spree/commit/1a51dcbb2911c09ba37da8eb8d1dd68ac0d31f7d) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Removed the SKU field's "PRODUCT-RED-S" placeholder. It looked like a SKU already assigned to the variant, so an empty SKU read as a real one.

- [#15607](https://github.com/spree/spree/pull/15607) [`7da99be`](https://github.com/spree/spree/commit/7da99bebfe562dc1e900dc88f4588e5d62a0db39) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added `installStaleBuildRecovery`, `isStaleBuildError`, `isReloadingForNewBuild` and `reloadForNewBuild`. When a lazy chunk fails because a deploy removed it, the page now reloads into the new build, from Vite's preload error or from the route error screen. `reportCaughtError` skips that error while the reload is under way, but never starts a reload itself, so a failing extension slot or plugin page cannot restart the panel. A build reloads for a missing chunk only once. If the reload comes back as the same build (its entry module is unchanged), the chunk is broken in that build, so no further reload happens and the error shows. A later deploy can reload again. Where the build cannot be named, a reload within 30 seconds of the last one is refused instead. Whatever the builds are called, a session reloads on its own at most twice in five minutes. No reload happens while offline or when session storage is blocked. A reload that a leave-page prompt cancels lapses after 5 seconds, and errors are reported again from then on. On a stale-build error, "Try again" reloads the page.

- [#15615](https://github.com/spree/spree/pull/15615) [`d4787ea`](https://github.com/spree/spree/commit/d4787ea16f5f0bc0de6c0544ab36ab4243a30f83) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The variant panel has a new Cost section with **Cost per item** and its **Currency**, and Bulk edit has a Cost per item column. Reports read this cost for cost of goods, gross profit and gross margin, and until now it could only be set through the Admin API. `VariantsCard` takes `currencies` and `defaultCurrency` for panels with no store context, as `PricesCard` does.

## 6.1.0

### Minor Changes

- [#15377](https://github.com/spree/spree/pull/15377) [`0f0425b`](https://github.com/spree/spree/commit/0f0425b21ff47eed3ff914ae36b8ea45eeed50db) Thanks [@mad-eel](https://github.com/mad-eel)! - A boolean table column can set `booleanStatuses` to choose the status dot each of its two states shows in the filter controls. By default `true` shows green and `false` red, which is backwards for a flag such as "failed".

- [#15130](https://github.com/spree/spree/pull/15130) [`d70fc9c`](https://github.com/spree/spree/commit/d70fc9c470b3a8efb0e89e6b10545c9dfd65bea7) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The product form's channel publications field is now `publications`, the name the Admin API uses for products, categories and collections alike. `productFormSchema`, the form defaults and `PanelProduct` no longer carry `product_publications`; a plugin that reads or writes that form field must use the new name.

- [#15437](https://github.com/spree/spree/pull/15437) [`6c6aa56`](https://github.com/spree/spree/commit/6c6aa56e708560a585402a0d816068f1989df6e9) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added `CustomFieldInput`, the input a custom field's type calls for (text, number, switch, date picker, single or multiple choice), which the admin dashboard and the seller panel now share. `customFieldValueError`, `invalidCustomFieldValues`, `choiceLabel` and `fieldTypeBoundKind` check a value against a field's rules in the browser.

- [#15566](https://github.com/spree/spree/pull/15566) [`c1483ab`](https://github.com/spree/spree/commit/c1483ab5916eee163ca63018c999b20923f35baf) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Fixed `ExportButton` on lists with pinned params or tabs: a **Current filter** export now holds exactly what the list shows. Before, it sent only the filter chips and the search, so it also held records the list leaves out, such as erased customers on the customers list. `ResourceTable` hands the params it sends with every page, `defaultParams` and the open tab's, to its actions as `pinnedParams`, and `ExportButton` sends the Ransack predicates among them; paging, sorting and `expand` are left out. **All records** is unchanged. `exportSearchParams` and `pinnedRansackParams` are exported for actions that build an export themselves.

- [#15080](https://github.com/spree/spree/pull/15080) [`bf5f3db`](https://github.com/spree/spree/commit/bf5f3dbc96321bea087a67acac05d119050a5f1b) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `OrderDocumentsCard` shows a Generate menu when the panel's API client registers `orderPaperwork.invoices.generate`, takes `canGenerate` to hide it on an order someone else invoices, and takes `notice` to show what invoicing still needs at the top of the Invoices section. `InvoiceUploadSheet` asks only for the file, its type and its number, keeps the dates and totals under "More details", and takes `totalRequired` for a document with no order to take the total from. In `PanelInvoiceCreateParams`, `issued_on` and `total` are now optional, and `external_reference` is removed. An invoice's row menu shows its metadata and external references. `AddressFormDialog` takes `companyHidden`, for a business address edited beside its owner's own name field. Adds `Subject.BusinessEntity`, `useGenerateOrderInvoice` and `canGenerateOrderInvoices`. `PanelOrderPaperwork`'s `invoices.list` and `documents.list` now take `{ page, limit }` and return the paginated response: the card reads every page, so no invoice or document is out of reach. An uploaded invoice can name the receipt it replaces, a document's actions follow its `can_be_changed`, and the Invoices section shows when a refresh or the buyer's invoice request failed to load.

- [#15374](https://github.com/spree/spree/pull/15374) [`f8a5b20`](https://github.com/spree/spree/commit/f8a5b2056dbf38e1936b5ac7c973cb780d32ecab) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added `LineItemCustomFields`, which shows a line's custom field values (label and value, in the store's time zone) under an order line.

- [#15460](https://github.com/spree/spree/pull/15460) [`e04e2ed`](https://github.com/spree/spree/commit/e04e2ed88bbbbf217998d8cb73a3c8549277aafd) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Adds the shared order paperwork components. `OrderDocumentsCard` shows an order's Invoices and Documents sections, with the buyer's open invoice request, uploads, downloads, sending an invoice again and deleting. `InvoiceUploadSheet` is its upload form, also used for commission invoices on a seller payout. A panel supplies the calls by registering `orderPaperwork` (`PanelOrderPaperwork`) on its API client. Adds `InvoiceKindBadge` and `invoiceKindLabel`, `useDownload` for files served only with credentials, and the hooks behind the card: `useOrderInvoices`, `useOrderInvoiceRequests`, `useOrderDocuments` and their create, update, delete and resend mutations.

- [#14823](https://github.com/spree/spree/pull/14823) [`39eab1a`](https://github.com/spree/spree/commit/39eab1a206eaf835917e19148490b46311f07949) Thanks [@mad-eel](https://github.com/mad-eel)! - `useResourceMutation` now refreshes its `invalidate` queries after a failure too, unless the failure is a field-level validation error. A refusal can still change the record: a declined charge leaves the payment failed, and the page now shows it without a reload.

- [#15346](https://github.com/spree/spree/pull/15346) [`688319f`](https://github.com/spree/spree/commit/688319ff52ae084ae68b4a0e347c9efc502b4837) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added `activityRegistry`, where a plugin registers how a timeline shows a kind of entry it records on the server (`kind`, an optional `subjectType`, a `Summary` and optional `Details` and `icon`), with `useActivityKinds` and `findActivityKind` to read it. Added `formatStoreTime`, which formats a time in the store's zone with any date-fns pattern; `formatStoreDateTime` and `formatStoreDate` now write month and day names in the admin's language. Added `ActivityTimeline`, the timeline section of an order's or a customer's page with its comment box, and `useActivityTimeline` for an entry renderer that needs the record it sits on; the `useActivities`, `useCreateComment`, `useUpdateComment` and `useDeleteComment` hooks behind it; and `ActorLabel` and `ActorAvatar`, which show the staff member or API key that did something. Added `submitOnModEnter`, a textarea's `onKeyDown` that submits its form on Cmd+Enter (Ctrl+Enter off a Mac).

- [#15369](https://github.com/spree/spree/pull/15369) [`161d98f`](https://github.com/spree/spree/commit/161d98fecb0dcecc003a956c5a558f3d9d434875) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added `MarketAvailabilityCard` for the shared product form, backed by the new optional `markets` entry of `PanelApiClient`. `MarketMultiCombobox` accepts any `{ id, name }` records and an `ariaLabel`.

- [#15091](https://github.com/spree/spree/pull/15091) [`7e69b75`](https://github.com/spree/spree/commit/7e69b75994bc5084419ee49bffc648dc5944451f) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The product form gains a gift card switch. Turning it on hides the inventory and tax cards and the shipping profile field. `GiftCardCard` takes `locked` to disable the switch on a product that has sold.

- [#15347](https://github.com/spree/spree/pull/15347) [`e3bcdcf`](https://github.com/spree/spree/commit/e3bcdcf84b35a2f8c51f4010e409f94a3dc9c2f7) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Adds `formatCustomFieldValue(value, fieldType, timezone, choiceLabel?)` and `isBlankCustomFieldValue`, so the admin dashboard, the seller panel and plugins show a stored custom field value the same way.

- [#15494](https://github.com/spree/spree/pull/15494) [`be80f4c`](https://github.com/spree/spree/commit/be80f4cfbbd17a91c444469d67092fd071aca8c6) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - New `useTrackingCarrierOptions(carriers)` hook for carrier pickers. It takes the list from the tracking carriers endpoint and returns the carrier ids sorted by label, and a `carrierLabel(id)` function. A carrier that shares its name with another gets its country appended, in the admin language, such as "InPost (Poland)" and "InPost (United Kingdom)".

### Patch Changes

- [#15089](https://github.com/spree/spree/pull/15089) [`d9a6e77`](https://github.com/spree/spree/commit/d9a6e7760a59b7211fff7fddf04105c530ed7342) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `useCustomFieldDefinitions` now loads every page of definitions instead of the first 100, so forms show and check every field of a resource.

- [#15551](https://github.com/spree/spree/pull/15551) [`03f1906`](https://github.com/spree/spree/commit/03f19063086659409790a123e65069d8bb84f137) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The credit note dialog on the order page no longer says a credit note gives money back. It now says a credit note credits an amount on the order's invoice and that any refund to the customer is made separately, when one is needed. The help under the amount field now says it is the amount to credit.

- [#15428](https://github.com/spree/spree/pull/15428) [`d7ce0e7`](https://github.com/spree/spree/commit/d7ce0e786db0c8e2284256a2b9ccd96467c91724) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Translations group every `{{count}}` with the locale's thousands separator. `getInitials` keeps emoji whole and skips name suffixes such as "III". The import and export buttons and the phone top bar keep their size while loading, and the primary sidebar collapses without animating on a cold load into settings.

- [#15460](https://github.com/spree/spree/pull/15460) [`e04e2ed`](https://github.com/spree/spree/commit/e04e2ed88bbbbf217998d8cb73a3c8549277aafd) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Fix: the "More details" help in `InvoiceUploadSheet` said the issue date comes from the order. An uploaded invoice's issue date defaults to the day of the upload in the store's time zone unless another date is entered, and the help now says so, in every language. It also says to enter the net total and tax when changing the total, since only a blank total is filled from the order. The form for a document with no order (`totalRequired`, used for a commission invoice on a seller payout) showed no help at all and now says the same about its issue date.

- [#15338](https://github.com/spree/spree/pull/15338) [`e835791`](https://github.com/spree/spree/commit/e8357916020c45a4a521e46e5ff898b2ba86309b) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added `unitsToReceive()` and `returnAwaitsGoods()`, which say how many units of a return line are still to arrive and whether a return can still be received.

- [#15534](https://github.com/spree/spree/pull/15534) [`ba7a1e8`](https://github.com/spree/spree/commit/ba7a1e8bc28086439c806820317e550ac00a1b3c) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The product form's bulk prices sheet no longer removes a variant's price when text such as `abc` is typed or pasted into a Price cell, or clears a compare-at price the same way. The cell keeps its value and a message above the grid says the entry is not a price.

- [#15467](https://github.com/spree/spree/pull/15467) [`249dbf8`](https://github.com/spree/spree/commit/249dbf891c783671356cfcf0155b6092a80eebe6) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - When one page header replaces another, the pinned table header row no longer drops back under the new page header for a moment. Only the page header that last measured itself clears the shared sticky offset.

- [#15515](https://github.com/spree/spree/pull/15515) [`6c9e2e8`](https://github.com/spree/spree/commit/6c9e2e8d5996b7002e0128ac816cbd48b012dd82) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Fixed the product form's Variants card keeping the variants it lists as "will be removed on save". After options are added to a saved product, variants that no longer match are now removed when the product is saved, unless **Keep all** is pressed. `VariantsCard` takes a `settled` counter that the page bumps after a successful save or a discard, and a `saving` flag that makes the card read-only while a save is in flight. Cancelling a variant's edit sheet or the bulk editor no longer replaces the saved variant at that row, so a later Discard brings back the right variants.

- [#15522](https://github.com/spree/spree/pull/15522) [`01637fc`](https://github.com/spree/spree/commit/01637fcc0337683aeab02a1a280b3c129206c5ba) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Typing a tag in `TagCombobox` that matches an existing tag in another letter case now picks the existing tag instead of offering to create a new one.

- [#15346](https://github.com/spree/spree/pull/15346) [`f0171a1`](https://github.com/spree/spree/commit/f0171a14934622de11a065b09efe35f8677d2d2e) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The order documents card separates its notices with the same subtle border as other cards and shows a customer's invoice request as a row like a payment's, and the link to package types in the variant sheet now looks like a link.

- [#15552](https://github.com/spree/spree/pull/15552) [`b01d8dc`](https://github.com/spree/spree/commit/b01d8dc0dae1482729100e6b655f546edc8fd9be) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The resource picker sheet's list uses the subtle divider between rows. Its "Select all matching" action is a ghost button instead of a link-styled one. `OrderDocumentsCard` shows each invoice and document file as a `FileDownload` attachment with its type icon, format and size. `formatFileSize` now comes from `@spree/dashboard-ui` and is still exported from here. Clicking the drop zone of `FileUploadField` no longer scrolls the page layout out of place. An invoice that has not been sent offers "Send" in its menu, not "Send again". Sending an invoice asks first, naming the invoice and, when given `customerEmail`, the address it goes to.

- [#15481](https://github.com/spree/spree/pull/15481) [`1f15347`](https://github.com/spree/spree/commit/1f15347426c25a204b3f2329d4f386e2f0901688) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `countryCodeSchema`, `currencyCodeSchema` and `localeCodeSchema` now accept only codes on Spree's lists, not every code of the right shape, so a form shows the error before the server rejects the code.

## 6.0.7

### Patch Changes

- [#15240](https://github.com/spree/spree/pull/15240) [`99daac6`](https://github.com/spree/spree/commit/99daac661d33c8b1a54f145a9b3689b558f0d11b) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Editing a stock location in the seller panel no longer turns customer pickup off. `PanelStockLocation` now requires the pickup setting, pickup stock policy, internal name, backorderable default and "propagate all variants" setting, so the shared form opens with the stored values instead of saving defaults over them.

## 6.0.6

### Patch Changes

- [#15236](https://github.com/spree/spree/pull/15236) [`321d9f0`](https://github.com/spree/spree/commit/321d9f0b0d00e71e0354a686b1dcf2a95d99bd54) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `@spree/dashboard-core` now ships its `CHANGELOG.md`, so what changed in the installed version can be read in `node_modules/@spree/dashboard-core/`.

- [#15195](https://github.com/spree/spree/pull/15195) [`2999886`](https://github.com/spree/spree/commit/2999886a21188c5e0e701ea57907d5179b26e12b) Thanks [@mad-eel](https://github.com/mad-eel)! - Added `toastMutationError`, which toasts a failed write in the words a form would show.

- [#15195](https://github.com/spree/spree/pull/15195) [`2999886`](https://github.com/spree/spree/commit/2999886a21188c5e0e701ea57907d5179b26e12b) Thanks [@mad-eel](https://github.com/mad-eel)! - `useServerErrors` gives a form kept in plain state the same server messages `mapSpreeErrorsToForm` gives a React Hook Form.

- [#15282](https://github.com/spree/spree/pull/15282) [`49121e1`](https://github.com/spree/spree/commit/49121e15450e0663bd29cd4005e7ab29dbfb7257) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The product editor's Tax card no longer lists a variant under "Variants with their own tax category" when that category is the same as the product's. The variant is listed again as soon as the product's category changes to a different one.

- [#14955](https://github.com/spree/spree/pull/14955) [`0e3f1b8`](https://github.com/spree/spree/commit/0e3f1b82817447b199f2df9bd57b5b813b7d3a69) Thanks [@mad-eel](https://github.com/mad-eel)! - `ResourceCombobox` and `ResourcePickerSheet` take a `minSearchLength` for a search that finds nothing below a minimum number of characters.

## 6.0.5

### Patch Changes

- [#15220](https://github.com/spree/spree/pull/15220) [`f32acce`](https://github.com/spree/spree/commit/f32accecc5873d951cbd5d57a8410aeffd33d7f8) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Plugins can now receive the errors the panels' error screens catch through `errorReporters` in `defineDashboardPlugin`, and mount session-wide components in the new `app.root` slot, each behind its own error boundary. `RouteErrorBoundary` takes an `onCatch` callback, and the router error screen both panels share retries by refetching the page's data.

- [#15230](https://github.com/spree/spree/pull/15230) [`53d2936`](https://github.com/spree/spree/commit/53d2936a5750d9a3b806b97a45c7712393b35622) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Resource tables now sort by clicking a sortable column header: the first click sorts ascending, the next flips the direction, and the header shows the current direction.

- [#15219](https://github.com/spree/spree/pull/15219) [`8092164`](https://github.com/spree/spree/commit/8092164492d6f006adb766d6f309255a6cf8c26f) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The product form's Variants card now lets a seller's client register a `list` of option types alone, so the seller panel offers the marketplace's option types and values to pick from without the actions that add new ones. The form fetches a product type's option types by id, so a type naming option types past the first 100 still offers them, in both panels.

- [#15216](https://github.com/spree/spree/pull/15216) [`40fe3a3`](https://github.com/spree/spree/commit/40fe3a3640c3964ddcf78842f7af36f31be059b1) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `ResourceImageField` takes a `disabled` prop that blocks picking or removing an image, for example while the owning form saves.
- Updated dependencies []:
  - @spree/core@6.0.5

## 6.0.4

### Patch Changes

- [#15177](https://github.com/spree/spree/pull/15177) [`ab8f82f`](https://github.com/spree/spree/commit/ab8f82fc5d4f91beb42447f84df9106d79e7a39a) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `AddressFormDialog` asks before discarding unsaved changes, whether it is closed with Cancel, Escape or by clicking outside, and its Save waits for a change when editing an address that is already filled in. A blank address stays saveable, so pressing Save shows what is still missing.

- [#15136](https://github.com/spree/spree/pull/15136) [`688ae75`](https://github.com/spree/spree/commit/688ae75c9bf25439928fadd2e914035cfc4803c2) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Refreshed the look of the admin dashboard and the seller panel: the Inter font, one 13px text size, a neutral palette with 12px corners and a near-black dark theme. Fields, cards, switches, tabs and alerts share one style, list tables lose their frame and gain a compact row density, and date filters use a range calendar. Records on detail pages sit under titled sections instead of cards nested in cards, and the settings nav sits beside the icon rail.
  
  For plugin authors, `@spree/dashboard-ui` adds `Section`, `StatItem`, `ProductIdentity`, `CurrencyLabel`, `DateRangePanel` and new icons, and `@spree/dashboard-core` adds `useTableDensity`. The card `variant` prop is deprecated and has no effect: group records under a `Section` instead.

- [#15136](https://github.com/spree/spree/pull/15136) [`688ae75`](https://github.com/spree/spree/commit/688ae75c9bf25439928fadd2e914035cfc4803c2) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The media library opens as a large dialog with search, type and usage filters, upload, grid or list view and sorting, and the Media page gains the same views. Product media opens in a full-screen editor and can be removed in bulk, with files only deleted once the product saves, and each variant picks its images from the product's own.
  
  `MediaPickerSheet` is deprecated in favour of `MediaPickerDialog`, and `useFormDeleteProductMedia` in favour of marking files in `removed_media_ids` and saving with `useCommitRemovedProductMedia`. Both old names keep working until the next minor release.

- [#15136](https://github.com/spree/spree/pull/15136) [`688ae75`](https://github.com/spree/spree/commit/688ae75c9bf25439928fadd2e914035cfc4803c2) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Payment methods became a Payments page: payment providers with their logos and status, manual payment methods, a Checkout order sheet for the order checkout offers them in, and the payment capture setting. Bogus is marked as a test gateway. Tax by shipping address moved to the Taxes page, and a new Storefront & checkout page holds the storefront URL, storefront access, checkout and address settings that used to be on the store page. Settings pages show a label beside its control on desktop, and the store timezone is a searchable picker.
  
  `@spree/dashboard-core` adds `SettingsContainer`, `SettingsFieldGroup`, `SettingsRow`, `SettingsSelectField`, `SettingsSwitchField` and `TimezoneCombobox`, and `SettingsSection` takes an `icon`. The payment methods list table (`payment-methods`) is gone, so columns a plugin added to it no longer show.

- [#15176](https://github.com/spree/spree/pull/15176) [`8a1a876`](https://github.com/spree/spree/commit/8a1a8765c15209a60e4eb8bfc447fb90adfbebd9) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added a developer inspector, opened from the user menu or with Ctrl/Cmd+Shift+D, that lists the dashboard's recent API requests with their request IDs. Every detail page that passes its record and endpoint to `PageHeader` gets View as JSON, with Copy JSON and Copy as curl. The Vite plugin records the installed `@spree/*` package versions for the diagnostics report.

- [#15181](https://github.com/spree/spree/pull/15181) [`9895bd8`](https://github.com/spree/spree/commit/9895bd8ce21f5201d52ed494cfa57d657b29bc50) Thanks [@dependabot](https://github.com/apps/dependabot)! - The dashboard packages accept i18next 27 and react-i18next 18 as peer dependencies, alongside i18next 26 and react-i18next 17.

- [#15177](https://github.com/spree/spree/pull/15177) [`ab8f82f`](https://github.com/spree/spree/commit/ab8f82fc5d4f91beb42447f84df9106d79e7a39a) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `ResourceTable` takes `onSearchChange`, and `useEmbeddedTableSearch` supplies it, so a record page can embed a list table whose state stays out of the URL. `hiddenColumns` leaves columns out of a table, and `framed` draws it as a card holding its toolbar and pagination, with no pinned header.

- [#15190](https://github.com/spree/spree/pull/15190) [`f9db63d`](https://github.com/spree/spree/commit/f9db63d5f25d75938bd813d14e5edf57580c470c) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `ReadRow`, `ResourceImageField` and the seller form schema move here from the dashboards. File and image upload fields hide their drop zone once a file is attached and offer Replace beside Remove.

- [#15177](https://github.com/spree/spree/pull/15177) [`ab8f82f`](https://github.com/spree/spree/commit/ab8f82fc5d4f91beb42447f84df9106d79e7a39a) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Updating a seller takes `returns_address`, written inline like `billing_address`. It is saved onto the seller's returns stock location, or a new one for a seller who has none, so the seller page edits it in place instead of opening the stock location. `@spree/dashboard-core` exports `EditStockLocationSheet`, so a record page can open a location's editor without leaving the page.
- Updated dependencies []:
  - @spree/core@6.0.4

## 6.0.3

### Patch Changes

- [#15111](https://github.com/spree/spree/pull/15111) [`b037880`](https://github.com/spree/spree/commit/b037880301f991a7386f0f83a6c98753fc1b08c9) Thanks [@mad-eel](https://github.com/mad-eel)! - The product form mapping now sends a product's categories, collections and tags only when they changed, so saving a product no longer removes ones added after the page was opened, from another tab, a bulk action or an import.

- [#15087](https://github.com/spree/spree/pull/15087) [`5de3074`](https://github.com/spree/spree/commit/5de3074693359ad16623f9d522a6d5ab64d4b5f6) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The table toolbar and the product form cards no longer call `crypto.randomUUID`, which browsers only provide on secure pages, so they work on a dashboard opened over plain HTTP at an address other than `localhost`. They use `randomUUID()` from `@spree/core`.
- Updated dependencies [[`5de3074`](https://github.com/spree/spree/commit/5de3074693359ad16623f9d522a6d5ab64d4b5f6)]:
  - @spree/core@6.0.3

## 6.0.2

### Patch Changes

- [#15029](https://github.com/spree/spree/pull/15029) [`4cfb2ab`](https://github.com/spree/spree/commit/4cfb2abfd613044e91a7e4b689f8294acb7dd700) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The command palette is now built on Base UI's Autocomplete instead of `cmdk`, so the dashboard no longer installs `cmdk` or any Radix packages. It looks and works the same: arrow keys move the highlight, Enter opens the highlighted row and Escape closes the palette. The `Command` components in `@spree/dashboard-ui` keep the props the dashboard uses: `shouldFilter` on `Command`, `value` and `onValueChange` on `CommandInput`, `value`, `keywords` and `onSelect` on `CommandItem`, and `heading` on `CommandGroup`. The `cmdk` options on `Command` for the highlighted row (`value`, `onValueChange`), custom matching (`filter`) and wrap-around (`loop`) are no longer available.
- Updated dependencies [[`7416961`](https://github.com/spree/spree/commit/7416961c06767a0ab558b0f244b41eaaef831c3b)]:
  - @spree/core@6.0.2

## 6.0.1

### Patch Changes

- [#15015](https://github.com/spree/spree/pull/15015) [`29d95e3`](https://github.com/spree/spree/commit/29d95e388efb42568cf16ccadbe7a106195ece7e) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Fixed the invitation link redirecting anyone already signed in to the dashboard instead of letting them accept. Someone signed in as the invited account now accepts with one click, and someone signed in as another account is asked to sign out first. The seller panel's acceptance page shares these screens: an existing account confirms its password instead of being asked to set a new one, and the seller invitation lookup now says whether the invitee has an account.

- [#15006](https://github.com/spree/spree/pull/15006) [`f227994`](https://github.com/spree/spree/commit/f227994feffde925ee3a0b21c2b2c661d91c08c4) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The admin dashboard now shows external references (the keys an ERP, PIM or CRM knows a record by) in the Metadata card, each with a copy button. They appear on product, order, category, company and seller pages, in the metadata sheet of returns and fulfillments, and in the stock location edit panel. The Admin API now returns external references for sellers too.

- [#15007](https://github.com/spree/spree/pull/15007) [`27bbcfa`](https://github.com/spree/spree/commit/27bbcfa8938e18bb54f10fd9685b784ed5587159) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - List filters in the admin dashboard are quicker to narrow. Dropdown menus show checkboxes instead of trailing checkmarks, and every multi-select row offers "Only" on hover to keep just that value, or "Select all" to widen back. Quick filters show the colours of the statuses they let through and a count when narrowed. The Add filter panel lists values as checkboxes under an "Any …" row that clears the field, statuses can be picked several at once, and clicking a filter chip reopens the panel on that field. The Add filter button is now an icon with a tooltip.

- [#15010](https://github.com/spree/spree/pull/15010) [`9f0550e`](https://github.com/spree/spree/commit/9f0550e81e0afe36148887814ac13bc94c09714d) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Store setup moved from a Getting Started nav entry to a checklist card above the account menu in the admin dashboard. It shows overall progress and every step, marks the next one to take, and each step goes straight to where it is done: a settings page, or the address and storefront dialogs opened in place. The card can be minimized to its header, and stays that way until expanded again. Like the old entry, it disappears once setup is done or for staff who cannot change the store. The Getting Started page and the seller panel's onboarding page use the same step icons, now exported from `@spree/dashboard-ui` as `StepIcon` and `StepProgressRing`. `AppShell` gains a `sidebarWidget` prop for cards pinned above the account menu.

- [#15004](https://github.com/spree/spree/pull/15004) [`6116abf`](https://github.com/spree/spree/commit/6116abf1ef311859ceada1f4d09face26cbf64d6) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The admin dashboard now shows metadata on every record that has it. Detail pages end their main column with Custom fields and Metadata, both folded to a header that counts what they hold, so the page leads with the record itself. Records listed inside another page (payments, fulfillments, returns, claims, exchanges, store credits, shipping labels, discounts, fees and seller requirement submissions) get a "View metadata" item in their row menu, and settings records edited in a side panel show it in a collapsed section; both appear only when the record has metadata.
- Updated dependencies [[`21dc28f`](https://github.com/spree/spree/commit/21dc28f68623bcd141a349b597b8b872fd57b9dd)]:
  - @spree/core@6.0.1

## 6.0.0

### Minor Changes

- [#14982](https://github.com/spree/spree/pull/14982) [`348c5bb`](https://github.com/spree/spree/commit/348c5bbeb94eb73dacbe3dbe10b8951eb469c553) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added `Subject.MaintenanceTaskRun`, the permission subject for maintenance task runs.

### Patch Changes

- [#14983](https://github.com/spree/spree/pull/14983) [`e22669b`](https://github.com/spree/spree/commit/e22669b5ac1bfa28febd3a7fd831ff3eecdd8649) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Fixed the dashboard crashing when a Save button started saving while the browser was translating the page.
- Updated dependencies [[`348c5bb`](https://github.com/spree/spree/commit/348c5bbeb94eb73dacbe3dbe10b8951eb469c553)]:
  - @spree/core@6.0.0

## 6.0.0-rc.7

Released with Spree 6.0.0.rc7, with no changes of its own. From this release the version matches the version of the Spree gems.

## 1.0.0-rc.6

### Minor Changes

- [#14971](https://github.com/spree/spree/pull/14971) [`98a79ca`](https://github.com/spree/spree/commit/98a79cab9387f5c0cd3ee55770305fcc8285111d) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Sellers can manage the downloadable files on their own digital products. The Seller SDK adds `products.digitalAssets` (`list`, `get`, `create`, `update`, `delete`), and the seller panel's product page shows the same Digital files card as the dashboard: upload, replace and delete files, and set per-file download limits. A file the marketplace delivers through its own provider is listed but cannot be replaced by the seller. The card now lives in `@spree/dashboard-core` as `DigitalAssetsCard`, and a panel enables it by registering `digitalAssets` on its API client; `readOnly` shows the files without any way to change them and `accept` narrows the file picker.
  
  Seller uploads are a marketplace decision: three store settings, edited on the dashboard's Marketplace settings page, say whether sellers may upload at all (off by default), which content types their files may have, and whether a file added to or replaced on an approved product sends it back to review. The seller `/me` response carries them under `store`, and the Admin SDK's `Store` type gains the three fields.

### Patch Changes

- [#14947](https://github.com/spree/spree/pull/14947) [`aebf883`](https://github.com/spree/spree/commit/aebf8832b6f207c0427f9f8384c2d6d0d7e1ae88) Thanks [@mad-eel](https://github.com/mad-eel)! - A delivery method's amount for the store's default currency is now saved with its other currencies, so leaving it blank means the method isn't offered in that currency, as the form says. Before, a blank default currency was saved as free. The admin dashboard and the seller panel share one per-currency amount editor, `CurrencyAmountsField` in `@spree/dashboard-core`, so sellers can price a method in every currency the marketplace sells in. Both forms ask for an amount in at least one currency.

- [#14967](https://github.com/spree/spree/pull/14967) [`6a1b118`](https://github.com/spree/spree/commit/6a1b118cd86262d30c0b4ddcb98f8ceec150de22) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The login page explains a refused sign-in when a staff account has been deactivated, instead of reporting a generic sign-in failure.
- Updated dependencies []:
  - @spree/core@0.3.0

## 1.0.0-rc.5

### Minor Changes

- [#14939](https://github.com/spree/spree/pull/14939) [`9c73a79`](https://github.com/spree/spree/commit/9c73a7908dbe35ecb0b3ce654f1b3d6705e9a0c3) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added custom field editing to variants, option types, sellers, promotions, gift cards, store credits, stock transfers, purchase orders, companies, payment methods, delivery methods, tax rates, product types, media and store settings. Sheets show the custom fields card only once the store defines a field for that type. On the product page, variant and media custom fields save with the sheet's Done, and widgets in their `product.variant.form_fields` and `product.media.form_fields` slots can save on Done through `onSave`. `FormActions` and `useFormSubmitShortcut` accept `dirty` for unsaved changes held outside the form. `client.customFields(ownerType, ownerId)` accepts each of these types.

- [#14935](https://github.com/spree/spree/pull/14935) [`ab4f2b0`](https://github.com/spree/spree/commit/ab4f2b055e7572d2f1d717a2e71e7630b16bd4f4) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added previews of Spree Enterprise features where they appear once installed: Quotes under Orders, Onboarding under Companies, Shopify under Sellers, Lots under Inventory, and Audit log in Users & permissions settings. Companies is now its own section in the sidebar rather than sitting under Customers. Set `VITE_SPREE_ENTERPRISE_PREVIEWS=false` at build time to leave the previews out. Settings entries accept a `badge`, and plugin pages under `/settings` get the settings page padding. Registry routes can sit under a built-in section (`/sellers/shopify`) instead of being taken by its record page.

- [#14932](https://github.com/spree/spree/pull/14932) [`af9df9f`](https://github.com/spree/spree/commit/af9df9fc1d423ca88db7761ec9467fedfda76cd1) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The orders and draft orders lists can be filtered by market and locale, and show both as optional columns. Table definitions gain a `locale` filter type that lists the store's languages by name.

- [#14940](https://github.com/spree/spree/pull/14940) [`44b1933`](https://github.com/spree/spree/commit/44b1933854a83f505b0b901b1fd57b1aa9ac167d) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added product page slots for plugins: `product.form_main` at the end of the main column, `product.media.form_fields` in the media editor, `product.media.actions` in the Media card, and `product.variant.form_fields` in the variant editor, with `seller.product.*` counterparts in the seller panel. `product.form_sidebar` now also renders on the new product page, and both column slots receive `mode`. Fields on a media or variant row register under the `product.media` and `product.variant` form keys and save with the product.

- [#14940](https://github.com/spree/spree/pull/14940) [`44b1933`](https://github.com/spree/spree/commit/44b1933854a83f505b0b901b1fd57b1aa9ac167d) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added `<resource>.form_fields` slots to the create and edit sheets for markets, stock locations, tax rates, tax categories, sales channels, policies, package types, product types, delivery zones, delivery methods, option types and customer groups. Fields a widget binds there save with the sheet. The seller panel's stock location and package type sheets use `seller.stock_location.form_fields` and `seller.package_type.form_fields`. `HostFormSlot` renders a slot that exposes a form which isn't wrapped in `FormProvider`.

### Patch Changes

- [#14938](https://github.com/spree/spree/pull/14938) [`7c295c4`](https://github.com/spree/spree/commit/7c295c4d40c8c130209cbdc54ade3914888987b3) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Moved the money, percentage, typed-amount, display-name and code-shape helpers and the list of currencies still in use into `@spree/core`, which the dashboard packages and the seller panel now depend on. `@spree/dashboard-core` still exports them under the same names.
  
  - A customer's average order value is now worked out exactly.
  - Calculator summaries show money with each currency's own number of decimals.
  - The bulk variant editor now reads `1,500` as fifteen hundred and `1,234.5` correctly when you type or paste a weight or dimension.

- [#14944](https://github.com/spree/spree/pull/14944) [`a0e5b66`](https://github.com/spree/spree/commit/a0e5b66419569d1e91d3b1eaf180444b73c65cd1) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added every status, kind and other value list the Spree API returns to `@spree/core`, each as a list of its values (`PRODUCT_STATUSES`, `MEDIA_TYPES`, …) and a type (`ProductStatus`, `MediaType`, …) — open where extensions may add values, closed otherwise — plus `subsetOf` for picking the values an action accepts with each one checked at compile time. The SDKs re-export these types instead of each carrying its own copy, so their names and values are unchanged. The dashboards and the seller panel build their status filters and action checks from these lists, so a status added on the server shows up without a dashboard change. Value lists the SDKs used to spell out inline, such as a seller transfer's `kind`, now have names of their own; `MediaType`, `CollectionRuleMatchPolicy` and `CollectionSortOrder` in `@spree/admin-sdk`, and `ClaimResolution` in `@spree/dashboard-ui`, now come from the generated lists under the same names. A seller's `tax_remittance` and `payouts_schedule_interval`, a claim's `resolution`, a collection's `sort_order`, a shipping label's `format`, purchase order and stock transfer statuses, and tax and commission lines' `taxability_reason` are now typed with their lists instead of as plain strings.
- Updated dependencies [[`a0e5b66`](https://github.com/spree/spree/commit/a0e5b66419569d1e91d3b1eaf180444b73c65cd1)]:
  - @spree/core@0.2.0

## 1.0.0-rc.4

### Patch Changes

- [#14917](https://github.com/spree/spree/pull/14917) [`dd72579`](https://github.com/spree/spree/commit/dd72579df100ac42e46137851941f292c378172e) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Apps no longer choose the versions of `@tanstack/react-table`, `@tanstack/react-hotkeys` and `@hookform/resolvers` used inside the dashboard packages: they are now regular dependencies, so upgrading them in an app (for example to React Table 9) no longer breaks type checking or the dashboard itself. Table column definitions are available as `DataGridColumn` from `@spree/dashboard-ui`. The TipTap menu extensions are pinned to the same version as the rest of the editor.
  
  `@spree/dashboard` and `@spree/seller-dashboard` now list the libraries they share with the app (React, TanStack Router and Query, React Hook Form, i18next, react-i18next and the Spree dashboard packages) as peer dependencies, so the app's copy is the only one. Before, an app on a different version got a second copy, which crashes React or makes plugins disappear. Apps must list these packages as their own dependencies; the starter templates now include React Hook Form, i18next and react-i18next.

- [#14907](https://github.com/spree/spree/pull/14907) [`04760bf`](https://github.com/spree/spree/commit/04760bf28c44a52fdf0c773af5fae7774b5910a1) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Ticking or unticking a value in the "Add filter" panel no longer reorders the list. Values selected when the panel opens are still shown first.

- [#14907](https://github.com/spree/spree/pull/14907) [`04760bf`](https://github.com/spree/spree/commit/04760bf28c44a52fdf0c773af5fae7774b5910a1) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Search pickers keep the option you pick instead of flickering and switching to another value while results load.

## 1.0.0-rc.3

### Minor Changes

- [#14856](https://github.com/spree/spree/pull/14856) [`05d6372`](https://github.com/spree/spree/commit/05d637294259a03b53e1849be6638bcb2b328d14) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The Admin and Seller APIs no longer return `display_*` money fields, so their types drop them; format the amount with its currency instead. The dashboard and seller panel format every amount in the admin's own language. `formatMoney` writes a currency's ISO 4217 decimals and takes `{ unitPrice: true }` for up to four.

- [#14859](https://github.com/spree/spree/pull/14859) [`9728851`](https://github.com/spree/spree/commit/9728851b963a288e89f00ab85bcb993d3ebf5293) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Plugins and host apps can now add pages outside a store, such as onboarding, sign-up and account pages. File routes go in the new `authenticatedRoutes` (signed-in users) or `publicRoutes` (anyone) directories of a plugin's `spree.dashboard` marker; registry routes take `scope: 'authenticated'` or `scope: 'public'` with a full URL path. Both mount at the root, outside the store layout, and a page that takes the path of a built-in page fails with an error naming it.

  The signed-in landing page at `/` can be replaced through the new `store_selection` slot, for example with a list of stores and a way to create one, and the login page renders extra content, such as a sign-up link, from the new `login.after` slot.

- [#14866](https://github.com/spree/spree/pull/14866) [`cbde8fe`](https://github.com/spree/spree/commit/cbde8fef8d27b91ef0cc415f3a7f69135b52113a) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `directUploads.create()` is replaced by `files.create()` and `files.upload()`, which uploads a file and resolves to a `signed_id` in one call, either straight to storage or in the request itself. The `signed_id` expires after a day. Every parameter that takes one is now named `signed_id` or `<slot>_signed_id` (`avatar_signed_id`, `logo_signed_id`, `attachment_signed_id`, `document_signed_id`, `file_signed_id`, `po_document_signed_id`, …). In `@spree/dashboard-core`, `useDirectUpload` becomes `useFileUpload({ visibility })`, and `signedIdParam` builds the three-state write for an image or document field.

### Patch Changes

- [#14852](https://github.com/spree/spree/pull/14852) [`3525c00`](https://github.com/spree/spree/commit/3525c00440076a17cce671f3e20801309d8ba586) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Money fields are now shown and read in the number format of the person using the dashboard, whatever the currency or market: an admin whose dashboard is in German types `1.234,56` for dollars and euros alike. Previously the format followed the currency's market, which was ambiguous when two markets shared a currency. `useFormCurrencyLocale` and the panel client's `markets` entry are removed; use `useMoneyLocale()`.

- [#14856](https://github.com/spree/spree/pull/14856) [`f508a38`](https://github.com/spree/spree/commit/f508a389f7f09f5ca85bfa32a2dfcec9517ea1bf) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Preferences of the new `money` type are shown with their currency's symbol in settings forms and as money in calculator summaries, instead of being guessed from the preference's name. `PreferenceField.type` documents the `money` type.

- [#14854](https://github.com/spree/spree/pull/14854) [`90af080`](https://github.com/spree/spree/commit/90af080e5e3745423475ef9deef21f4dfc0bb71b) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - List methods of documented endpoints now accept typed filter and sort parameters, generated from the filters each endpoint actually accepts; methods of endpoints the API reference does not document yet keep loose parameters. A misspelled filter, a filter the endpoint does not support, or an unknown sort field is now a type error instead of a request that silently returns the unfiltered list. `ProductListParams`, `CategoryListParams`, `CollectionListParams` and `OrderListParams` keep their names and are now generated; they no longer accept arbitrary keys. Filters an app adds through its own extensions can be sent unchecked inside `q` (`list({ q: { erp_id_eq: 'ERP-1' } })`), generated as declarations with `spree filters types`, or declared by hand by extending `<Resource>FilterExtensions` and `<Resource>SortExtensions`. The filter building blocks (`TextFilters`, `SortKey`, …) are exported for those declarations.

  The dashboard's allowed-origins search, delivery zones by profile, and several filters and sorts on payment methods, sellers, option types, markets, custom field definitions and gift cards now take effect; the API used to ignore them.

## 1.0.0-rc.2

### Patch Changes

- [#14845](https://github.com/spree/spree/pull/14845) [`9a0a293`](https://github.com/spree/spree/commit/9a0a293e2e91dccce3024f74013ade4599bbff08) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Fixed type checking in projects that install the dashboard or seller panel with pnpm. The generated route file imported the routes through the package's `node_modules` link, where TypeScript cannot find the dashboard's own dependencies, so `tsc` reported hundreds of "Cannot find module" errors. It now imports them from the installed location again. Under pnpm that location includes the package version, so an upgrade rewrites the import paths in `routeTree.gen.ts`.

## 1.0.0-rc.1

### Minor Changes

- [#14785](https://github.com/spree/spree/pull/14785) [`4bd1741`](https://github.com/spree/spree/commit/4bd1741677b202f11c13b792bf16e62301d2c5cd) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added an email template editor under Settings → Emails → Templates. Merchants edit the emails customers receive, the email layout and shared blocks with a code editor that suggests variables and marks problems by line, next to a live preview (desktop and mobile, email and plain text). Edits save as drafts and go live when published; drafts can be discarded, templates reverted to Spree's default, test emails sent to yourself, and earlier versions restored from the history. A banner shows when a Spree upgrade changed a default the store customized, with a side-by-side comparison. The email settings page gains a Branding card for the colors and font of customer emails, with a preview. `@spree/dashboard-ui` adds a `CodeEditor` (deep import `@spree/dashboard-ui/ui/code-editor`) and a `useDebouncedValue` hook; `@spree/dashboard-core` adds the `EmailTemplate` permission subject.

### Patch Changes

- [#14818](https://github.com/spree/spree/pull/14818) [`7fa7a64`](https://github.com/spree/spree/commit/7fa7a647d5372641fa45ff6fc9c52892bf791a1c) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Search pickers (customers, products, sellers and others) now search again each time they open, so a record created elsewhere in the dashboard shows up without reloading the page.

- [#14764](https://github.com/spree/spree/pull/14764) [`291238d`](https://github.com/spree/spree/commit/291238dfc0b05f9b322f9e51d6cd3737006ba430) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Fixed the seller panel opening with an empty sidebar when a seller returned with a live session but no remembered seller, for example after the browser cleared site storage. The panel now loads the seller's permissions once it knows which seller is active.

- [#14747](https://github.com/spree/spree/pull/14747) [`a0151c1`](https://github.com/spree/spree/commit/a0151c15a268356f5a5ba236850b8ee7405e9ae7) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Fixed the setup screen of a new project reloading while the merchant was filling it in. The generated route file now refers to installed packages by their stable location, and `spree add` generates it right after installing, so the first dev start has nothing to rewrite. Upgrades also no longer rewrite every line of that file, so its diff shows only the pages an upgrade added.

- [#14789](https://github.com/spree/spree/pull/14789) [`f52fc12`](https://github.com/spree/spree/commit/f52fc12c788bae7edcba264e43e5da7a6c58f25f) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Tier threshold and discount inputs now carry accessible names, so screen readers announce what each field is.

- [#14789](https://github.com/spree/spree/pull/14789) [`f52fc12`](https://github.com/spree/spree/commit/f52fc12c788bae7edcba264e43e5da7a6c58f25f) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The tiers editor for the tiered percent and tiered flat rate calculators now reads and writes tiers as a list of `{ threshold, value }` entries, the shape Spree 6.0 stores them in. It still reads the old hash keyed by threshold, so a calculator the upgrade has not converted yet opens correctly.

## 1.0.0-beta.8

## 1.0.0-beta.7

### Patch Changes

- [`928c1ba`](https://github.com/spree/spree/commit/928c1bac9370491fa45a3a38062550b0e98cb95a) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Fixed the dashboard failing to start in newly created projects.

  Since 1.0.0-beta.4, a fresh project's dashboard stopped before rendering with `SyntaxError: ... does not provide an export named 'useSyncExternalStore'`. The store setup form had switched to deep imports into `@spree/dashboard-ui` and `@spree/dashboard-core`, which makes Vite handle Base UI in a way that leaves one of its dependencies unconverted. The form uses the package entry points again. Base UI returns to 1.8.0; the 1.5.0 pin in the previous release did not help.

## 1.0.0-beta.6

## 1.0.0-beta.5

## 1.0.0-beta.4

### Minor Changes

- [#14716](https://github.com/spree/spree/pull/14716) [`9cd3d42`](https://github.com/spree/spree/commit/9cd3d42efa3aaf9297dd574a7d960f92a60b17e9) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Host apps that build their own screens on the dashboard packages can now import the sign-in building blocks directly: `@spree/dashboard/components/spree/auth-shell` (`AuthShell`), `@spree/dashboard/hooks/use-auth-providers` (`useAuthProviders`, plus `authCallbackErrorKey` for the errors the SSO callback redirects back with) and `@spree/dashboard/schemas/auth` (the auth form schemas). The `admin.fields.setup.*` translations moved to `@spree/dashboard-core`, so `StoreSetupFields` renders translated outside the full dashboard too.

### Patch Changes

- [#14730](https://github.com/spree/spree/pull/14730) [`6742c1a`](https://github.com/spree/spree/commit/6742c1a868acc124b1773be8db187c7f512aa040) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Fixed the Edit prices grid on a market with a comma decimal saving a typed `19.50` as 1950. A period followed by anything other than three digits is now read as a decimal point, and the grid shows exactly the amount it will save.

- [#14717](https://github.com/spree/spree/pull/14717) [`c2d6f40`](https://github.com/spree/spree/commit/c2d6f4091dadeefc20539e20cb91b788e490d03a) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `@spree/dashboard-core` now exposes `@spree/dashboard-core/client` (`adminClient`) and `@spree/dashboard-core/api-client` (`setApiClient`), so a small app that only needs the Admin API client and sign-in no longer bundles the whole framework through the package entry point. `StoreSetupFields` imports only the modules it uses, cutting a minimal app that mounts it from about 2.2 MB to 0.9 MB of JavaScript.

- [#14714](https://github.com/spree/spree/pull/14714) [`741345d`](https://github.com/spree/spree/commit/741345da3694a761b842f08ba4913abc9e23910a) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `@types/spark-md5` is now a regular dependency. The package ships TypeScript source, so its consumers type-check `use-direct-upload`, and `tsc` failed with "Could not find a declaration file for module 'spark-md5'" unless each app installed the types itself.

- [#14727](https://github.com/spree/spree/pull/14727) [`a862b80`](https://github.com/spree/spree/commit/a862b80014fc5aa8ecddca1008917eda9f17635f) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The dashboard now refers to customers by their 6.0 class name, `Spree::Customer`, instead of the pre-6.0 `Spree::User`. This fixes the Customers list's Tags filter, which always showed "No results", along with customer permission checks and customer custom fields. `client.customFields('Spree::Customer', id)` is now supported; `'Spree::User'` keeps working until 6.1.

- [#14721](https://github.com/spree/spree/pull/14721) [`5f2b412`](https://github.com/spree/spree/commit/5f2b412966a3beb29ceab3e53064e00aec5ee93a) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - An exchange's replacement fulfillment, its packing slip and the Exchanges card now name the replacement product instead of the original one.

- [#14691](https://github.com/spree/spree/pull/14691) [`86d4b93`](https://github.com/spree/spree/commit/86d4b93193e9ee3537d61601a1b8f975f6cba679) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added a "no store access" screen for admins who sign in without a role on any store, replacing the sign-in redirect loop they hit before. Hosts can replace the screen by registering on the new `no_store_access` slot (`NO_STORE_ACCESS_SLOT` and `NoStoreAccessSlotContext` from `@spree/dashboard-core`).

- [#14676](https://github.com/spree/spree/pull/14676) [`854ebfe`](https://github.com/spree/spree/commit/854ebfe510cfded6d574485bb090e9a33e27e78d) Thanks [@RomanMaluf-Vaypol](https://github.com/RomanMaluf-Vaypol)! - Added a complete Spanish (mostly Rioplatense/voseo) translation bundle for the admin dashboard. The language picker now lists "Español" with every framework and page string covered — the dashboard and dashboard-core ships matching `es.json` files with full key parity against `en.json`.

## 1.0.0-beta.3

## 1.0.0-beta.2

## 1.0.0-beta.1

### Major Changes

- [#14458](https://github.com/spree/spree/pull/14458) [`da49f27`](https://github.com/spree/spree/commit/da49f27a5da1e40dbd4ce0901f8d4b21573d98df) Thanks [@mad-eel](https://github.com/mad-eel)! - Renamed stock items to stock levels.

  Spree 6.0 renames `Spree::StockItem` to `Spree::StockLevel`, and the admin API and SDK follow. There is no compatibility shim on the client side, so update your code before upgrading:

  - `client.stockItems` is now `client.stockLevels`, and it calls `/stock_levels` instead of `/stock_items`.
  - The `StockItem` type is now `StockLevel`, and `StockItemUpdateParams` is now `StockLevelUpdateParams`.
  - `StockLevelUpdateParams` also gains `reason`, which labels a count correction in the stock history.
  - `client.stockMovements` is new, and reads the typed stock history behind those levels.
  - A variant's `stock_items` array is now `stock_levels`, on both reads and writes.
  - `Subject.StockItem` is now `Subject.StockLevel` in `@spree/dashboard-core`. The old name stays as a deprecated alias for one release.
  - Prefixed ids change from `si_…` to `sl_…`. Ids you stored earlier no longer resolve.

  Webhook endpoints keep working: Spree publishes both `stock_level.*` and the older `stock_item.*` events for one release, so existing subscriptions keep firing. The dashboard's event picker now offers the `stock_level` names, and shows any `stock_item` subscription you already have under its Custom section. Move your subscriptions over before Spree 6.1, when the old names stop being published.

### Minor Changes

- [#14410](https://github.com/spree/spree/pull/14410) [`fdd88eb`](https://github.com/spree/spree/commit/fdd88eb3d2d7ac36a710a2af38593a8f4c83f2bf) Thanks [@mad-eel](https://github.com/mad-eel)! - Add dashboard pages for business customers and tax configuration.

  Companies get a list and a detail page with their branches, tax registration
  and exemption certificates; a branch has its own page listing the buyers
  authorised to purchase for it. Customers gain the same tax registration panel
  on their profile. Tax rates get a settings page, and a market can now name the
  tax engine that prices it — showing what that engine cannot handle, so a
  merchant learns about a gap while configuring rather than from a tax bill.

  The admin SDK gains the customer tax-identifier endpoints and `tax_provider`
  on market params.

- [#14591](https://github.com/spree/spree/pull/14591) [`8e5dc20`](https://github.com/spree/spree/commit/8e5dc20147ff24f53dd73b506c3f06a074d3d302) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Volume pricing: quantity breaks, percentage tiers and a price-list CSV.

  A price list can now carry a ladder per variant — a unit price from each
  quantity up — edited as tier rows in the price spreadsheet, and a catalog's
  percentage adjustment can step by quantity too. The catalog's price column
  shows how many tiers a variant carries, with the ladder on hover and a note
  that fixed tiers set the price regardless of the percentage.

  A price list's prices can be exported and imported as CSV, one rung per row
  keyed by SKU, from the list's own page and from the catalog that owns it.
  The import merges: rows in the file are written, a blank price removes that
  rung, and rungs the file does not mention are left alone. The admin SDK's
  price, price list and import types carry the new fields, and the import
  create call accepts the price list to merge into.

### Patch Changes

- [#14521](https://github.com/spree/spree/pull/14521) [`9cee487`](https://github.com/spree/spree/commit/9cee487fdce34c5f2ec873fc1d965196bd716663) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - New address forms pre-select the store's default country.

  The Admin store payload now includes `default_country_code` (the same country the default market already answers). The shared address dialog uses it for new records and leaves an existing address's country alone.

- [#14632](https://github.com/spree/spree/pull/14632) [`67594a5`](https://github.com/spree/spree/commit/67594a56921fbc5d584b371ede94b0b83f2035ea) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Country pickers load the country list once per page and reuse it.

  The list is reference data and does not change at runtime, so later address fields and country selects no longer call the API again.

- [#14413](https://github.com/spree/spree/pull/14413) [`99573b0`](https://github.com/spree/spree/commit/99573b0c717225e652e6d449b4b85f1e10f3600b) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Edit the admin profile in a dialog opened from the user menu instead of a settings page. The `/settings/profile` route is removed; `TopBar` takes an `onEditProfile` handler and hides the menu item when none is supplied.

- [#14456](https://github.com/spree/spree/pull/14456) [`3a1ac28`](https://github.com/spree/spree/commit/3a1ac2851a59cf0e498af27a60e70caac3a5788e) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Fix an endless reload when a store sets a non-English admin language.

  i18next was initialized with the stored language but only the English bundle, so it resolved the language to the fallback and reported English no matter what was stored. The store-default reconciler compares those two values to decide whether the page needs reloading, saw a permanent mismatch, and reloaded on every boot — each reload rotating a refresh token until the API's rate limit stopped it.

  Every bundle is now registered when i18next starts, so the stored language resolves to itself and the reconciler reloads only when the language genuinely changes.

- [#14378](https://github.com/spree/spree/pull/14378) [`027ed08`](https://github.com/spree/spree/commit/027ed08056df9608554c80e343cdf24d6699d9f5) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Redesign the user dropdown's theme and language controls into a compact "Preferences" section: theme is now a segmented control (System / Light / Dark) and language is a select-style pill.

- [#14637](https://github.com/spree/spree/pull/14637) [`9b8a7d5`](https://github.com/spree/spree/commit/9b8a7d57967ec31659959547555dde6780e8ef10) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Keep list and quote toolbar buttons working after the TipTap 3.31 pin. Two copies of prosemirror-model made wrap throw; pinning one version (and deduping it in the Vite plugin) restores the stock TipTap commands. Enter still persists as its own paragraph.

- [#14635](https://github.com/spree/spree/pull/14635) [`496431d`](https://github.com/spree/spree/commit/496431d8e902269b8a5b05c9f2393eafc7e6b78b) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added a settings overview page to the seller panel, matching the operator dashboard's card grid of reachable settings areas.

- [#14514](https://github.com/spree/spree/pull/14514) [`3473696`](https://github.com/spree/spree/commit/3473696bb08408addca8ef4665748c694b64b6d1) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Fix the filter panel crashing in the seller panel. `TableToolbar`, `ResourceCombobox` and `MediaPickerSheet` required a `StoreProvider` to scope their query keys, so opening a filter panel in a panel that has no store — the seller panel, whose tenant is a seller — threw "useStore must be used within a StoreProvider". They now scope by tenant, which is the store in the operator's dashboard and the seller in the seller panel, so cached results can no longer be shared between two sellers of the same store either.

- [#14594](https://github.com/spree/spree/pull/14594) [`4156d50`](https://github.com/spree/spree/commit/4156d50a142497858377e3159a1c2c28182cb978) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Stop the translations editor marking itself dirty on open, and refresh the translations page after a save or a catalog edit.

  The rich-text cell was treating TipTap's mount-time paragraph wrap as an unsaved change against descriptions stored as plain text. Translation queries now share one cache prefix so saving a translation, editing the source record, or importing a translations CSV invalidates the coverage grid instead of leaving it stale.

## 0.13.1

### Patch Changes

- [#14353](https://github.com/spree/spree/pull/14353) [`8bf0dd0`](https://github.com/spree/spree/commit/8bf0dd070c9369549c54a9233bca97111d7aff11) Thanks [@ifizza](https://github.com/ifizza)! - Searchable and sortable custom fields now appear as first-class product table columns. Definitions can be marked searchable/sortable from the definition form, and the new `metafieldColumns` prop on `ResourceTable` merges them into the column selector, the Sort dropdown, and the filter panel — with operators matching each field type. `ColumnDef` gains an `expand` field so a visible column can declare the association the list request must expand.

- [#14363](https://github.com/spree/spree/pull/14363) [`705e515`](https://github.com/spree/spree/commit/705e515ac881d071f45c768359380bd0ea5d23bd) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - **Breaking (Admin API):** `type` on imports and exports is now the API shorthand (`"products"`, `"customers"`, `"product_translations"`, `"orders"`, `"gift_cards"`, `"coupon_codes"`, `"newsletter_subscribers"`) instead of the Ruby class name (`"Spree::Imports::Products"`). `ImportType` and `ExportType` are typed accordingly.

  Creating an import or export accepts either form, so a `type` read back from the API round-trips. Ransack filters (`type_eq`) are unaffected — they match the database column and still take the class name.

  Polymorphic type fields follow the same convention: `owner_type` on imports and `item_type` on import rows now return `"store"` / `"product"` rather than `"Spree::Store"` / `"Spree::Product"`.

- [#14363](https://github.com/spree/spree/pull/14363) [`705e515`](https://github.com/spree/spree/commit/705e515ac881d071f45c768359380bd0ea5d23bd) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The CSV import sheet now offers a downloadable example file alongside the existing (headers-only) template, so you can see a populated CSV before preparing your own — or import it as-is. The examples are Spree's own sample data, the same files `rake spree:load_sample_data` uses, served through `GET /api/v3/admin/imports/example` and pinned to the installed Spree version so they always match your import schema. Import types with no example file simply omit the link.

- [#14357](https://github.com/spree/spree/pull/14357) [`f811d1e`](https://github.com/spree/spree/commit/f811d1ee5f604e24f86aa59be3317f87627fe3c7) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The top-bar "View store" link is now only shown when the store has a storefront URL configured (`preferred_storefront_url`), and the sidebar store switcher is a real switcher: it lists every store the signed-in admin can access and navigates between store dashboards, rendering a plain header (no dropdown) for single-store admins. The switcher trigger also gains a localized accessible name.

## 0.13.0

### Minor Changes

- [#14342](https://github.com/spree/spree/pull/14342) [`202d846`](https://github.com/spree/spree/commit/202d846374270c75e19b23cea5498ea559577f67) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Add per-channel order routing rule management. `@spree/admin-sdk` gains `channels.orderRoutingRules.{list,get,create,update,delete}` (nested under `/channels/:channel_id/order_routing_rules`) plus `orderRoutingRules.types()` for rule-kind discovery; the admin `Store` type now exposes `preferred_order_routing_strategy`. The dashboard's channel edit sheet embeds a routing-rules editor — drag-to-reorder priority, per-rule active toggles, an "Add rule" picker fed by the types endpoint (offering only kinds not yet on the channel; rule kinds are unique per channel), and schema-driven preference forms for rule kinds that declare preferences. The editor renders only when the channel's effective routing strategy is Rules. `Subject.OrderRoutingRule` is available for permission checks.

- [#14341](https://github.com/spree/spree/pull/14341) [`dc33237`](https://github.com/spree/spree/commit/dc332372b918ffeb92252c33372a1d71a221a7d4) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Improve editing of quantity-bounded price rules. A blank upper-bound preference (`max_quantity`, `max_uses`, `maximum_amount`, …) now shows "Unlimited" instead of an empty required-looking field across every preferences form. The Volume price rule gains a dedicated editor that renders minimum quantity before maximum, so a case-pack minimum reads in a natural order.

## 0.12.0

## 0.10.2

### Patch Changes

- Fix the collapsed icon sidebar leaking a nav item's label when the item carries a badge. The collapse rule hid only the last `span` of the menu button, and a trailing badge took that slot — the label stayed visible and wrapped, breaking the collapsed layout. Both the label and badge are now hidden explicitly in collapsed icon mode.
