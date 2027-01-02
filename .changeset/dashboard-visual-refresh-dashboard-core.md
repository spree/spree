---
"@spree/dashboard-core": patch
---

The counters on Home have coloured icons, and the metric tiles and page headers have more room. On a phone, a page's actions move below its title when they would hide it. Reopening a table's filter panel right after setting a filter starts at the list of fields again. `PageTabs` looks like `Tabs`, and every upload area looks the same. Added `PersonAvatar`: a person has the same round picture, or initials in the same colour, in lists, the user menu and timelines. Added `DetailList`, which puts a line between its `ReadRow`s; wrap `ReadRow` in it, as it is now a `dt` and `dd` pair. The product form's media, variants, prices, stock and digital files are headed sections with one frame each, and SEO shows a preview whose fields open with a pencil. `MarketAvailabilitySection` and `GiftCardSection` go inside `StatusCard` and `TaxCard`, which accept children. `PricesCard` no longer needs `productName`.
