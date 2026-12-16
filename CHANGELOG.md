# Changelog

What changed in each Spree release, newest first. The Spree gems and the npm packages that carry the Spree version are released together, so one section covers them all. Each npm package also ships a `CHANGELOG.md` of its own changes.

Releases before 5.6.0 are on the [GitHub releases page](https://github.com/spree/spree/releases).

## 6.1.1 (2026-12-16)

The first patch release of Spree 6.1. Merchants can now enter what each variant costs them, so the margin reports stop counting items as free, and can discount products by tag. A store pickup is taxed where the customer collects it. The release also fixes two problems that stopped upgrades from 6.0, and dashboard tabs left open across a deploy.

```bash
npx spree upgrade
```

---

### ✨ New features

- **Product tags promotion rule.** Discount products by their tags directly, without making an automated collection first. The rule matches any, all or none of the chosen tags, and a line item discount applies only to the matching products. [#15585](https://github.com/spree/spree/pull/15585)

### 🧭 Admin dashboard improvements

- **Cost per item.** The product page's variant panel has a Cost section, and Bulk edit has a Cost per item column, in the admin dashboard and the seller panel. Gross profit and gross margin reports read this cost; until now it could only be set through the Admin API. [#15615](https://github.com/spree/spree/pull/15615)
- **Price cells take typing.** In the Prices grid and other spreadsheet-style tables, typing into a selected cell starts editing it, as in a spreadsheet. The SKU field no longer shows a placeholder that looked like a real SKU. [#15611](https://github.com/spree/spree/pull/15611)
- **Rich-text originals in the translations editor.** The Original column shows a formatted description with its paragraphs, lists and links, matching the editor beside it. [#15608](https://github.com/spree/spree/pull/15608)

### 🐛 Bug fixes

- A store pickup is taxed at the pickup location instead of the customer's address, with Spree's own tax rates and with Avalara. [#15586](https://github.com/spree/spree/pull/15586) by @mad-eel
- Open carts no longer keep the previous provider's tax after their market switches to another tax provider, such as Avalara. [#15571](https://github.com/spree/spree/pull/15571)
- An admin dashboard or seller panel tab left open across a deploy loads the new version instead of failing on the next page it opens. [#15607](https://github.com/spree/spree/pull/15607)
- Password reset and import emails link to the right page when the dashboard or seller panel is served under a sub-path, such as `/dashboard/`. [#15597](https://github.com/spree/spree/pull/15597), [#15598](https://github.com/spree/spree/pull/15598) by @coneybeare
- A product's or policy's old storefront link keeps working after its slug changes, as category and collection links already did. [#15593](https://github.com/spree/spree/pull/15593)
- Searching carts in the back office for a long word no longer fails. [#15591](https://github.com/spree/spree/pull/15591)
- An AI agent that changes a variant's price is told which fields to use instead of being told the change succeeded when it did not. [#15588](https://github.com/spree/spree/pull/15588)
- An app can no longer use a refresh token again after its replacement is in use. [#15570](https://github.com/spree/spree/pull/15570)
- Apps can request OAuth scopes registered in the store's configuration, so connecting an AI assistant that asks for every advertised scope no longer fails. [#15573](https://github.com/spree/spree/pull/15573)
- Sample data loads into stores that do not sell in USD. [#14995](https://github.com/spree/spree/pull/14995)
- Imports with blank tag names, searches with a non-text value and time-based collections of a deleted store no longer fail. [#14984](https://github.com/spree/spree/pull/14984)

### ⬆️ Upgrading from 6.0

- The upgrade converts legacy orders that have no locale into carts, using their market's default locale, instead of leaving them behind. It now stops when any order fails to convert, unless `SKIP_FAILED_ROWS=true` is set. [#15620](https://github.com/spree/spree/pull/15620), with work from [#15595](https://github.com/spree/spree/pull/15595) by @coneybeare
- The upgrade no longer stops on Stripe webhook keys that spree_stripe 5.x stored without encryption. [#15596](https://github.com/spree/spree/pull/15596) by @coneybeare
- `spree upgrade` (`@spree/cli` 3.9.2) moves projects created before Spree 6.1 to pnpm 12 instead of stopping at their admin apps with `ERR_PNPM_UNEXPECTED_STORE`. Commit the updated `package.json` and `pnpm-workspace.yaml` files, and update any pnpm version named in CI or a Dockerfile. [#15569](https://github.com/spree/spree/pull/15569)

### 🛠 Developer experience

- The Spree base image requires `@spree/cli` 3.9.0 or later, the first release that runs commands directly inside the container. [#15587](https://github.com/spree/spree/pull/15587)

### 📚 Documentation

- The upgrade guides now say which steps run on your machine, which on deploy, and which on production afterwards. [#15556](https://github.com/spree/spree/pull/15556)
- The webhooks reference is split into a page per event group, with guides to handling events, verifying signatures and the typed TypeScript receiver. [d9b3ce1](https://github.com/spree/spree/commit/d9b3ce177e36c6f5f88f35fc932d256a48fe9b9f)
- The multi-tenant and Klaviyo guides are updated for Spree 6. [#15579](https://github.com/spree/spree/pull/15579), [#15580](https://github.com/spree/spree/pull/15580)
- The old API v2 reference is archived, so docs search and the docs MCP server answer with the Spree 6 APIs. [#15577](https://github.com/spree/spree/pull/15577)

---

### 📦 Package versions

| Package | Version |
| --- | --- |
| Spree gems | `6.1.1` |
| `@spree/sdk`, `@spree/admin-sdk`, `@spree/seller-sdk`, `@spree/core` | `6.1.1` |
| `@spree/dashboard`, `@spree/dashboard-core`, `@spree/dashboard-ui`, `@spree/seller-dashboard`, `@spree/dashboard-sentry` | `6.1.1` |
| `@spree/cli` | `3.9.2` (unchanged) |
| `create-spree-app` | `2.6.0` (unchanged) |

**Full Changelog:** https://github.com/spree/spree/compare/v6.1.0...v6.1.1

## 6.1.0 (2026-12-11)

Spree 6.1 is the first minor release of Spree 6. Stores can now issue invoices, receipts and credit notes, edit placed orders and follow each one on a timeline, sell gift cards as products, ask shoppers to fill in custom fields, and publish collections per channel. It also adds payment method rules, a Klaviyo integration and plain reasons for failed payments, and moves a project's Docker build onto the new Spree base image.

```bash
npx @spree/cli@latest upgrade
```

---

### 🌟 Highlights

#### Invoices, receipts and credit notes

Spree now issues the paperwork for an order: a numbered invoice, receipt or credit note as a PDF, in the name of the company that sold the goods. Nothing is issued until you add your company details, so a store that invoices in another system sees no change.

- Add your company details under **Settings → Business entities**: legal name, address, tax numbers and a number series of its own. A store that sells from several companies adds each one, and each market can sell as a different company.
- Generate a document from the order page, or turn on automatic issuing. Orders then get an invoice or receipt when they are paid, and a credit note when they are refunded or edited.
- Upload invoices issued in another system, and keep other paperwork on the order, such as a buyer's purchase order.
- Customers get each invoice by email, and a customer who got a receipt can ask for an invoice. On a marketplace, sellers upload their own invoices from the seller panel.

**Learn more:** [Invoices & Documents](https://spreecommerce.org/docs/user/orders/invoices) · [Business Entities](https://spreecommerce.org/docs/user/settings/business-entities) · [Developer guide](https://spreecommerce.org/docs/developer/core-concepts/invoices) · [#15080](https://github.com/spree/spree/pull/15080), [#15440](https://github.com/spree/spree/pull/15440), [#15460](https://github.com/spree/spree/pull/15460), [#15476](https://github.com/spree/spree/pull/15476), [#15479](https://github.com/spree/spree/pull/15479), [#15487](https://github.com/spree/spree/pull/15487)

#### Order edits and the order timeline

You can now change a placed order and see what the change does before you save it. Every order also keeps a timeline of what happened to it and who did it. The timeline starts with this release, so older orders show only what happens from now on.

- Add or remove items, change quantities or add a discount on a placed order. Before anything is saved, the totals show the new shipping, tax and promotions, and whether the customer owes more or is owed money back.
- The timeline lists payments, refunds, shipments, edits, returns, exchanges and claims, and the emails sent to the customer. Each entry names the staff member or API key behind it.
- Staff leave comments for each other on an order or a customer. Customers never see them.

**Learn more:** [Processing Orders](https://spreecommerce.org/docs/user/orders/processing-orders#how-to-edit-an-order) · [Orders developer guide](https://spreecommerce.org/docs/developer/core-concepts/orders#editing-a-placed-order) · [#15101](https://github.com/spree/spree/pull/15101), [#15346](https://github.com/spree/spree/pull/15346), [#15547](https://github.com/spree/spree/pull/15547)

#### Gift cards you can sell

Gift cards can now be sold as products. The price of each variant is the amount on the card, and the card is emailed to whoever the shopper names.

- Turn on **This product is a gift card** on a product and add one variant per amount, such as $25, $50 and $100.
- Shoppers can name a recipient for each card, with a message and a send date up to 90 days ahead.
- Cards are issued once the order is paid in full, and the order page lists the cards it issued.
- Canceling an order with a refund cancels the cards nobody has spent from.

**Learn more:** [Selling Gift Cards](https://spreecommerce.org/docs/user/loyalty/selling-gift-cards) · [Store Credits & Gift Cards developer guide](https://spreecommerce.org/docs/developer/core-concepts/store-credits-gift-cards) · [#15091](https://github.com/spree/spree/pull/15091)

#### Custom fields your customers fill in

Custom fields gain date and choice types and validation rules, and they are now fully translatable. For the first time, shoppers can fill them in themselves, through the Store API.

- Ask for a delivery date or a gift message at checkout, extra details at registration, or an engraving on each item. Product types decide which products ask for a field per item.
- Set rules on a field: required, a minimum and maximum, a pattern, or a fixed list of choices. A value that breaks them is refused.
- What shoppers enter shows on the order, in order emails and in webhooks. On a marketplace, sellers see it on their orders.
- **Fully translatable.** Translate a field's label, each of its choices and its text values into every language you sell in, under **Manage translations** on the field and on each product, category, collection or option type. Shoppers, order emails and webhooks get them in the shopper's language, with your original wording where a translation is missing.

**Learn more:** [Custom Fields](https://spreecommerce.org/docs/user/settings/custom-fields) · [Custom Fields developer guide](https://spreecommerce.org/docs/developer/core-concepts/custom-fields) · [Translating custom fields](https://spreecommerce.org/docs/user/settings/custom-fields#how-to-translate-a-custom-field) · [#15089](https://github.com/spree/spree/pull/15089), [#15347](https://github.com/spree/spree/pull/15347), [#15374](https://github.com/spree/spree/pull/15374), [#15373](https://github.com/spree/spree/pull/15373), [#15419](https://github.com/spree/spree/pull/15419), [#15437](https://github.com/spree/spree/pull/15437)

#### Collections you publish, with more rules

Collections and categories are now published per sales channel, and automatic collections can do much more. After the upgrade every existing collection and category is published on every active channel, so shoppers see no change.

- Publish a collection or a category on the channels you choose, with an optional start and end date. Hiding a category hides its subcategories.
- Build automatic collections from ten kinds of rule: tag, category, product type, price, on sale, in stock, title, seller, recently published and custom field.
- Add hand-picked products to an automatic collection, and exclude a product its rules would match.
- Use a collection as a condition of a promotion.

**Learn more:** [Collections](https://spreecommerce.org/docs/user/products/collections) · [Publishing categories and collections](https://spreecommerce.org/docs/developer/core-concepts/products#publishing-categories-and-collections) · [#15130](https://github.com/spree/spree/pull/15130)

### ✨ More new features

- **Carts in the dashboard.** **Orders → Carts** lists the carts shoppers started but have not checked out, newest first, each active or abandoned. A cart is abandoned once it has not changed for the store's abandoned-cart window, as the reports count it. Filter by status, or to the carts that have an email you can follow up, open a cart to see what it holds, and export the list as CSV. AI agents can search, read and export carts too. [#15566](https://github.com/spree/spree/pull/15566)
- **Payment method rules and several accounts per provider.** Decide when a payment method is offered at checkout: by sales channel, market, order total, customer group or company. A store can also connect the same provider more than once, such as one Stripe account for Europe and another for the United States, each limited to its own markets. [#15110](https://github.com/spree/spree/pull/15110)
- **Klaviyo.** The new `spree_klaviyo` gem sends customers, newsletter sign-ups and order events to Klaviyo, and can let Klaviyo send chosen order emails instead of Spree. Install it with `spree add klaviyo`. Stores that used the 1.x extension keep their connection. [#15128](https://github.com/spree/spree/pull/15128) by @mad-eel
- **Products kept out of chosen markets.** A product sells in all markets, in all markets except some, or only in some. A market that excludes a product never shows it in listings, search, collections or the Google feed, and its carts cannot add it. [#15090](https://github.com/spree/spree/pull/15090), [#15369](https://github.com/spree/spree/pull/15369)
- **Why a payment failed.** A failed payment records its reason, such as insufficient funds or an expired card. The order shows it in plain words with the provider's own message and code, reports group failed payments by reason, and a storefront gets a category it can use to tell the customer what to do next. [#15442](https://github.com/spree/spree/pull/15442), [#15559](https://github.com/spree/spree/pull/15559) by @mad-eel, [#15560](https://github.com/spree/spree/pull/15560)
- **Charge a saved Adyen card from the admin.** Staff can add a payment with a customer's saved Adyen card to a draft or unpaid order, as they already can with Stripe. A refund the provider refuses is now kept on the payment as failed, with the provider's reason. [#15463](https://github.com/spree/spree/pull/15463)
- **Order delivered email.** Customers can get an email when their parcel is delivered. Marking a fulfillment as delivered asks whether to send it, and the template can be edited like the other emails. [#15332](https://github.com/spree/spree/pull/15332)
- **Promotion exclusions work per product.** A promotion that excludes products or categories now leaves only those items at full price and still discounts the rest of the order. Category rules gain "None of these categories". [#15285](https://github.com/spree/spree/pull/15285)
- **Several EU VAT numbers and tax accounts per company.** A business entity holds one EU VAT number per country, and each document prints the number for the country its goods ship from. Stores that sell from several companies can give each one its own Avalara company code. [#15453](https://github.com/spree/spree/pull/15453), [#15454](https://github.com/spree/spree/pull/15454)
- **Call logs for integrations.** An integration can keep a log of every call it makes to its service, with the request, the response and how long it took. Avalara uses it, and warns on the market form when a stock location has no full address. [#15377](https://github.com/spree/spree/pull/15377) by @mad-eel
- **More tracking carriers.** The carrier list grows from 16 to 38. Carriers with a separate tracking site in each country, such as InPost, DPD and GLS, are listed once per country, and InPost UK is new. [#15494](https://github.com/spree/spree/pull/15494) with @technicallyshane
- **Each variant's own GTIN in the Google feed.** The Google Merchant Center feed takes each variant's GTIN from its barcode and sends only valid ones. [#15420](https://github.com/spree/spree/pull/15420), [#15427](https://github.com/spree/spree/pull/15427)
- **Webhooks for catalogs and price lists.** New events tell an integration when a product joins or leaves a catalog or a price list, and when a price on a price list is created, changed or removed. [#15520](https://github.com/spree/spree/pull/15520), [#15365](https://github.com/spree/spree/pull/15365), [#15380](https://github.com/spree/spree/pull/15380), [#15392](https://github.com/spree/spree/pull/15392), [#15469](https://github.com/spree/spree/pull/15469), [#15483](https://github.com/spree/spree/pull/15483) by @KacperMekarski
- **More for AI assistants.** An assistant connected to the MCP server can read invoice and order document files, an order's changes and its timeline. It finds a record by the name you use for it: an order number, a product's slug or a customer's email. Every tool now has a readable title, such as "Cancel an order". [#15449](https://github.com/spree/spree/pull/15449), [#15558](https://github.com/spree/spree/pull/15558), [#15402](https://github.com/spree/spree/pull/15402)
- **Dutch.** The dashboard, the seller panel, the emails and the API messages are available in Dutch. [#15548](https://github.com/spree/spree/pull/15548)

### 🧭 Admin dashboard improvements

- **Email a customer in one click.** A customer's email address on the order and customer pages opens your mail client. [#15564](https://github.com/spree/spree/pull/15564)
- **One place for an order's payments.** Payments are a list that shows how each one was paid. Clicking a payment opens a sheet with its card or wallet, its captures and refunds, a link to the payment at the provider, and a Refund button. [#15444](https://github.com/spree/spree/pull/15444)
- **Saved payment methods on the customer page.** A customer's saved cards and other saved ways to pay are listed with their brand, expiry and the payment method they were saved with, and staff can remove one. [#15444](https://github.com/spree/spree/pull/15444)
- **Card checks in plain words.** A payment's address and security code checks say what the result means and what to do before shipping. The checks are now recorded for Adyen and PayPal payments as well as Stripe. [#15480](https://github.com/spree/spree/pull/15480), [#15471](https://github.com/spree/spree/pull/15471)
- **Connect a service where you need it.** The Taxes page and the market form offer to connect an installed tax service such as Avalara, and the Emails page offers Klaviyo. The integrations gallery loads in one go and no longer lists test gateways. [#15395](https://github.com/spree/spree/pull/15395), [#15531](https://github.com/spree/spree/pull/15531)
- **Destructive actions ask first.** Discarding an order change, disabling a webhook endpoint and deleting a category now ask for confirmation, and confirmations name the record they act on. [#15552](https://github.com/spree/spree/pull/15552)
- **Prompts that say what happens.** The prompts for settling a seller's balance, creating a credit note and canceling a claim, return or exchange in the seller panel now describe what Spree really does. [#15551](https://github.com/spree/spree/pull/15551)
- **Steadier pages, better on phones.** Pages hold still while they load, long product names wrap instead of pushing columns away, long tag lists collapse to "+N", and the dashboard respects the notch on phones. Fields in a row line up. [#15428](https://github.com/spree/spree/pull/15428), [#15394](https://github.com/spree/spree/pull/15394)
- **Categories list.** The categories list and tree show placeholders while they load and a clear message when nothing matches. [#15367](https://github.com/spree/spree/pull/15367)

### 🐛 Bug fixes

- The "Return refunded" email waits until the money has gone back. With a payment provider that confirms refunds later, such as Adyen, it used to be sent straight away, with the requested amount shown as refunded even if the provider then failed the refund. Klaviyo's Return Refunded metric follows the same rule. [#15567](https://github.com/spree/spree/pull/15567)
- A filtered export holds exactly what its list shows, also on lists with tabs. A filtered customers export no longer includes erased customers. [#15566](https://github.com/spree/spree/pull/15566)
- A request retried with the same idempotency key while the first attempt is still running is no longer run twice. The retry gets `409` with `Retry-After`, and the SDKs wait and retry it. [#15565](https://github.com/spree/spree/pull/15565)
- A return can be received in parts. Each receipt adds to what has arrived, units can be split into resellable and not resellable, and the rest can be received later. [#15338](https://github.com/spree/spree/pull/15338)
- Customers can no longer open a return or exchange for an item that has not shipped. Staff still can. [#15491](https://github.com/spree/spree/pull/15491)
- A claim whose refund the payment provider refuses goes back to approved instead of reading resolved with nothing refunded. [#15528](https://github.com/spree/spree/pull/15528)
- A refund made through the Admin API for a return is linked to that return and limited to what the return is owed. A refund with no amount is refused instead of refunding everything left. [#15530](https://github.com/spree/spree/pull/15530)
- Canceling an order paid with a gift card puts the money back on the card. [#15372](https://github.com/spree/spree/pull/15372)
- Removing store credit from a cart and applying it again no longer stops the order from being placed. [#15529](https://github.com/spree/spree/pull/15529)
- A coupon applied to a draft order uses up its usage limit only when the order is placed. [#15536](https://github.com/spree/spree/pull/15536)
- A draft order cannot be completed with no items, or with goods to ship and no shipping address. [#15521](https://github.com/spree/spree/pull/15521), [#15492](https://github.com/spree/spree/pull/15492)
- Completing a draft order whose payments do not cover its total is refused before any payment is taken. [#15473](https://github.com/spree/spree/pull/15473)
- Orders in currencies with three decimal places, such as Kuwaiti dinar, can be placed. [#15475](https://github.com/spree/spree/pull/15475)
- An order's market, channel and currency are set when it is created. Moving a draft to another market through the API used to answer as if it worked and keep the old prices. [#15517](https://github.com/spree/spree/pull/15517)
- A manual discount staff give on a placed order is listed on the order in the Store API, so its amounts add up to the total. [#15518](https://github.com/spree/spree/pull/15518)
- Splitting a fulfillment moves only the units asked for, and a quantity larger than the fulfillment holds is refused. [#15478](https://github.com/spree/spree/pull/15478)
- A delivery method that is hidden and then shown again is offered to carts that already had their delivery options. [#15370](https://github.com/spree/spree/pull/15370)
- With stock held during checkout, a cart is no longer refused while another stock location still has the item free. [#15523](https://github.com/spree/spree/pull/15523)
- A link checker or mail scanner that opens a digital download link no longer uses up one of the buyer's downloads. [#15516](https://github.com/spree/spree/pull/15516)
- A card declined at checkout through Stripe, Adyen or PayPal counts in the Failed payments report. [#15382](https://github.com/spree/spree/pull/15382), [#15557](https://github.com/spree/spree/pull/15557)
- A saved Stripe card is charged from the admin only while it still belongs to the order's customer, a refusal shows at once, and capturing such a payment on a placed order works. [#14823](https://github.com/spree/spree/pull/14823) by @mad-eel
- A payment taken for a cart that cannot become an order, or for an order that is already paid, is voided or refunded on its own instead of staying with the merchant. Adyen no longer lets a shopper pay for a cart that cannot be completed. [#15435](https://github.com/spree/spree/pull/15435) by @mad-eel
- A payment counts only in its cart's currency. A cart that changes currency cancels its unused payment sessions. [#15506](https://github.com/spree/spree/pull/15506)
- Adyen payments captured at checkout are captured at once, whatever capture delay the Adyen account sets. [#15383](https://github.com/spree/spree/pull/15383) by @mad-eel
- An Adyen payment that is still under review is accepted at checkout, reads Pending and cannot be captured until Adyen authorizes it. It fails if Adyen later refuses it. [#15418](https://github.com/spree/spree/pull/15418) by @mad-eel
- A saved Adyen card removed in Spree is removed at Adyen too, so checkout stops offering it. [#15406](https://github.com/spree/spree/pull/15406) by @mad-eel
- Klarna, Riverty and Affirm payments that the Adyen account captures by itself read as paid. Turn on "Adyen captures Klarna, Riverty and Affirm automatically" on the payment method. [#15561](https://github.com/spree/spree/pull/15561) by @mad-eel
- When Avalara refuses an address at checkout, the message says whether to check the shipping or the billing address, and a wrong billing address is caught before the order is placed. [#15537](https://github.com/spree/spree/pull/15537) by @mad-eel
- Changing the credentials of an active integration checks the connection first, so wrong details are refused instead of going live. [#15544](https://github.com/spree/spree/pull/15544) by @mad-eel
- The default tax category can no longer be deleted or switched off, which left products taxed at zero. [#15477](https://github.com/spree/spree/pull/15477)
- An HS code or a country of origin that is not valid is refused when a variant is saved. [#15474](https://github.com/spree/spree/pull/15474)
- Variants that no longer match a product's options are removed on save, as the Variants card says. [#15515](https://github.com/spree/spree/pull/15515)
- Options added on the Variants card always show on the storefront's option picker. [#15550](https://github.com/spree/spree/pull/15550)
- Typing text into a cell of Edit prices no longer deletes the price. [#15534](https://github.com/spree/spree/pull/15534)
- The category tree shows every category in stores with more than 100 categories. [#15358](https://github.com/spree/spree/pull/15358)
- Bulk Add tags no longer adds a tag twice or creates "Sale" beside "sale". [#15522](https://github.com/spree/spree/pull/15522)
- The products CSV export fills in the seller name. [#15532](https://github.com/spree/spree/pull/15532)
- After importing prices into a catalog, View records opens that catalog. [#15470](https://github.com/spree/spree/pull/15470) by @KacperMekarski
- Negative amounts in CSV exports are plain numbers again, so spreadsheets include credit notes and refunds in sums. [#15472](https://github.com/spree/spree/pull/15472)
- With Meilisearch, totals, filter counts and price ranges leave out products a buyer's catalogs hide. [#15425](https://github.com/spree/spree/pull/15425)
- Dashboard lists load small thumbnails instead of the full-size uploads. [#15390](https://github.com/spree/spree/pull/15390)
- The dashboard's back button returns to the list with its page, filters and sort. [#15391](https://github.com/spree/spree/pull/15391)
- Pinned table header rows sit below the page header instead of under it. [#15467](https://github.com/spree/spree/pull/15467)
- Deleting a stock location keeps its transfers receivable and its stock history. [#15335](https://github.com/spree/spree/pull/15335)
- A purchase order closed by a delivery that over-delivers one line no longer keeps the missing units of another line as incoming stock. [#15336](https://github.com/spree/spree/pull/15336)
- Setting a customer's address as the default for shipping no longer clears their default billing address, and the other way round. [#15334](https://github.com/spree/spree/pull/15334)
- Deleting a company's default address moves the default to another address of that company. [#15533](https://github.com/spree/spree/pull/15533)
- A buyer who leaves a company no longer keeps its prices, tax registration and payment rules on an older cart. [#15464](https://github.com/spree/spree/pull/15464)
- Staff can no longer empty a role of permissions they do not hold themselves, and the role editor leaves those permissions as they are. [#15464](https://github.com/spree/spree/pull/15464)
- Customers and staff can no longer be saved with a malformed email address, and valid addresses such as `o'brien@example.com` are accepted. [#15353](https://github.com/spree/spree/pull/15353)
- An anonymized customer and their orders can be saved again. [#15350](https://github.com/spree/spree/pull/15350) by @technicallyshane
- Password reset tokens are no longer written to the job log. [#15524](https://github.com/spree/spree/pull/15524)
- A guest's cart token stops opening the cart once a customer takes it over. On a channel that hides prices, guests cannot recover them through filters and sorts. A digital download waits until the order is paid. A limited promotion cannot be redeemed past its limit by checkouts that finish at the same moment. [#15508](https://github.com/spree/spree/pull/15508), [#15543](https://github.com/spree/spree/pull/15543)
- Creating or changing a webhook endpoint needs permission to read every kind of record it would receive. Adding an allowed origin needs the admin role. A customer whose email staff change is signed out everywhere. [#15507](https://github.com/spree/spree/pull/15507)
- Naming a customer on an order through the Admin API needs permission to read customers. Tax categories, gift variants and option values from outside the store are refused. [#15505](https://github.com/spree/spree/pull/15505)
- An email template preview can no longer exhaust the server's memory. Customer tags in the customer export are protected from spreadsheet formulas. A delivery method's tracking link must be an http or https address. [#15509](https://github.com/spree/spree/pull/15509)
- The API's request size limit also applies to requests that do not state their length. [#15409](https://github.com/spree/spree/pull/15409)
- Creating a seller with the name of a deleted seller works. [#15412](https://github.com/spree/spree/pull/15412) by @enderahmetyurt
- A seller's CSV import and export no longer reach data the seller panel keeps from them, such as status, tags and tax category. [#15501](https://github.com/spree/spree/pull/15501)
- The seller approval email links to the seller panel instead of the staff dashboard. [#15535](https://github.com/spree/spree/pull/15535)
- Seller panel forms show the server's validation messages on the right field. [#15540](https://github.com/spree/spree/pull/15540) by @KacperMekarski
- Sellers can check a tax registration number with the registry when the store has a way to check it. [#15542](https://github.com/spree/spree/pull/15542) by @KacperMekarski
- Saving a delivery zone with a list of members through the Admin API replaces its members with that list. [#15493](https://github.com/spree/spree/pull/15493) by @KacperMekarski
- Codex and Claude Code can sign in to a store's MCP server, also on MySQL. [#15414](https://github.com/spree/spree/pull/15414), [#15514](https://github.com/spree/spree/pull/15514), [#15527](https://github.com/spree/spree/pull/15527) by @mad-eel

### ⬆️ Upgrading from 6.0

- **Run the upgrade with the newest CLI.** `npx @spree/cli@latest upgrade` does that without changing your project first. The CLI your project has installed runs the upgrade, and two steps of this one are new: 3.9.0 moves the Docker build onto the base image, and 3.9.1 fixes the `image_processing` line described below.
- **`image_processing` in your Gemfile.** Spree 6.1 needs `image_processing` 2. Projects created before 6.1 have `gem 'image_processing', '~> 1.2'` in `server/Gemfile`, and with that line Bundler keeps Spree on 6.0 and reports no error. `spree upgrade` (CLI 3.9.1) removes the version and updates the gem with Spree. Without the CLI, change the line to `gem 'image_processing'` before `bundle update`. [#15431](https://github.com/spree/spree/pull/15431)
- **Migrations.** 31 new migrations. They create the tables for invoices, business entities, order changes, the timeline, payment method rules, publications, collection exclusions, gift card recipients, custom field choices and translations, and integration call logs, and add columns to existing tables. None rewrites existing rows, so they finish quickly on a large store. `npx @spree/cli@latest upgrade` installs and runs them; otherwise run `bin/rails spree:install:migrations db:migrate`. [#15080](https://github.com/spree/spree/pull/15080), [#15089](https://github.com/spree/spree/pull/15089), [#15090](https://github.com/spree/spree/pull/15090), [#15091](https://github.com/spree/spree/pull/15091), [#15101](https://github.com/spree/spree/pull/15101), [#15110](https://github.com/spree/spree/pull/15110), [#15130](https://github.com/spree/spree/pull/15130), [#15338](https://github.com/spree/spree/pull/15338), [#15346](https://github.com/spree/spree/pull/15346), [#15347](https://github.com/spree/spree/pull/15347), [#15377](https://github.com/spree/spree/pull/15377) by @mad-eel, [#15396](https://github.com/spree/spree/pull/15396) by @KacperMekarski, [#15419](https://github.com/spree/spree/pull/15419), [#15437](https://github.com/spree/spree/pull/15437), [#15442](https://github.com/spree/spree/pull/15442), [#15453](https://github.com/spree/spree/pull/15453), [#15490](https://github.com/spree/spree/pull/15490), [#15527](https://github.com/spree/spree/pull/15527) by @mad-eel
- **Data steps.** `spree upgrade` (`bundle exec rake spree:upgrade` without the CLI) then runs six steps in order. Each is safe to run again. They publish every existing collection and category on every active channel, record whether each collection membership came from a rule or was hand-picked, move Spree's own data out of custom fields, and add the new scheduled jobs. One more step stores custom field choices as records and changes nothing for a store coming from 6.0. The membership step is two bulk updates over `spree_product_collections`, so it is the one that grows with the size of the catalog. Run the steps from the command line, not from a deploy script. [#15130](https://github.com/spree/spree/pull/15130), [#15419](https://github.com/spree/spree/pull/15419), [#15437](https://github.com/spree/spree/pull/15437), [#15376](https://github.com/spree/spree/pull/15376)
- **Scheduled jobs.** 6.1 adds three jobs: one announces scheduled publications every 5 minutes, one rebuilds automatic collections daily, and one deletes old integration call logs daily. In development the last upgrade step adds them to `config/recurring.yml`: review the change and commit it. On a deployed server the step changes nothing and fails until a release that schedules the jobs is deployed. With Sidekiq or another scheduler it prints the cron lines for you to add. [#15376](https://github.com/spree/spree/pull/15376), [#15130](https://github.com/spree/spree/pull/15130), [#15377](https://github.com/spree/spree/pull/15377) by @mad-eel
- **Docker build.** `spree upgrade` moves the project's Docker build onto the Spree base image, `ghcr.io/spree/spree-base:6`: it replaces `server/Dockerfile` and the development compose file with the stock ones. At a terminal it asks first, with yes as the default, and `--yes` makes the move. If you changed those files, pass `--no-base-image` to keep your own build, or bring your changes back afterwards. The move needs `@spree/cli` 3.9.0 or newer, so update the CLI before you upgrade. pnpm 11 and later wait a day before they install a newly published version; the upgrade guide shows how to exempt Spree's packages. [#15214](https://github.com/spree/spree/pull/15214), [#15562](https://github.com/spree/spree/pull/15562)
- **pnpm 12 and Node.js 26.** Spree's own tooling moves to both. An existing project moves when it chooses: pins to pnpm 10 or 11 and Node.js 22 or 24 keep working. The upgrade guide lists the steps. [#15482](https://github.com/spree/spree/pull/15482)
- **Meilisearch.** Run `spree task search:reindex` once after upgrading (`bin/rails spree:search:reindex` without the CLI). Until then, buyers limited to curated catalogs find no products, and products indexed before the upgrade do not carry their market restrictions in the index. [#15425](https://github.com/spree/spree/pull/15425), [#15090](https://github.com/spree/spree/pull/15090)
- **Storefront and Store API changes to check.**
  - On a signed-in customer's cart, payment session calls and the tax registration fallback need the customer's JWT. The cart token alone now answers `401`. A guest's cart is unchanged. [#15451](https://github.com/spree/spree/pull/15451)
  - The cart token stops opening a cart once a customer has taken it over. [#15508](https://github.com/spree/spree/pull/15508)
  - A cart ships only to the countries of its market. Saving a shipping address in another country answers `422` with `ship_address_outside_market`. Offer only the market's countries at checkout, and send `market_id` when two markets share a currency. [#15369](https://github.com/spree/spree/pull/15369)
  - Categories and collections are served only on channels where they are published. Product search filters by collection through `q[in_collection]` only. A renamed collection or category still answers at its old permalink. [#15130](https://github.com/spree/spree/pull/15130)
  - New publishable keys are server-side by default, and existing keys are not. Untick **Server-side key** for a key that goes into a browser or a mobile app. [#15490](https://github.com/spree/spree/pull/15490)
- **SDK changes to check.**
  - The `locale`, `currency` and `country` options of `@spree/sdk`, `@spree/admin-sdk` and `@spree/seller-sdk` now suggest the codes from `@spree/core` (`LocaleCode`, `CurrencyCode`, `CountryCode`) and still accept any string, so a value read from a URL or a cookie needs no change. [#15495](https://github.com/spree/spree/pull/15495)
  - `per_page`, `include`, `includes`, `orderToken` and `bearerToken` are type errors and log a warning. Use `limit`, `expand`, `spreeToken` and `token`. [#15398](https://github.com/spree/spree/pull/15398)
- **Refund events.** `return.refund_completed` and `refund.completed` are new. They are published when the money has gone back, which for a provider that confirms refunds later is after `return.refunded` and `refund.requested`. A storefront or integration that sends its own "return refunded" email should send it from `return.refund_completed`. [#15567](https://github.com/spree/spree/pull/15567)
- **Admin API and dashboard changes to check.**
  - An order's `market_id`, `channel_id` and `currency` are accepted on create only. An update that sends them ignores them. An integration that creates orders must send the `market_id` of the market that sells to the shipping country. [#15517](https://github.com/spree/spree/pull/15517), [#15369](https://github.com/spree/spree/pull/15369)
  - A custom field definition's `field_type` and `resource_type` cannot change after it is created (`422`). New definitions are hidden from the storefront unless the request sends `storefront_visible`. [#15089](https://github.com/spree/spree/pull/15089)
  - Adding products to an automatic collection now succeeds instead of answering `422`. Saving a collection's rules rebuilds its products in a background job, so the products follow shortly after the response. [#15130](https://github.com/spree/spree/pull/15130)
  - The admin and seller sign-in endpoints refuse a browser request from an origin that is neither the API's own nor listed under **Settings → Allowed origins**. [#15507](https://github.com/spree/spree/pull/15507)
  - A host app that embeds the dashboard or the seller panel needs `@tanstack/react-router` 1.171 or later. [#15464](https://github.com/spree/spree/pull/15464)
- **Ruby changes to check.**
  - Code that creates categories or collections with `create!` must go through `Spree.category_create_workflow` or `Spree.collection_create_workflow`, or publish them itself. Otherwise no storefront shows them. [#15130](https://github.com/spree/spree/pull/15130)
  - A `publications` set is saved with its record. Code that assigns `product.product_publications = [...]` on a saved product must now call `save`. [#15130](https://github.com/spree/spree/pull/15130)
  - Code that inserts collection memberships directly must set `source` (`manual` or `rule`). The column becomes required in 6.4. [#15130](https://github.com/spree/spree/pull/15130)
  - A payment method of your own that charges saved cards must declare `unattended_payments_supported?`, or it leaves the **Add payment** dialog. PayPal cannot charge a saved card with no buyer present, so it is no longer offered there. [#15463](https://github.com/spree/spree/pull/15463), [#15442](https://github.com/spree/spree/pull/15442)
  - `has_prefix_id` raises at load time for a prefix with an underscore or a digit. Use letters only. [#15423](https://github.com/spree/spree/pull/15423)
  - `image_processing` moves to 2.x. An app that sets `config.active_storage.variant_processor = :mini_magick` must add `mini_magick` to its own Gemfile. [#15431](https://github.com/spree/spree/pull/15431)
  - A custom search provider that counts in its own index should filter on the buyer's catalogs, and a service registered as `products_for_context_service` must accept `market:`. [#15425](https://github.com/spree/spree/pull/15425), [#15369](https://github.com/spree/spree/pull/15369)
- **Custom fields.** Spree no longer keeps payment gateway errors and media source addresses in custom fields. The upgrade moves them to `payment.metadata` and the media file's `external_url` column and deletes the two definitions. Before you deploy, check on 6.0 that no payment's metadata already holds the key `gateway_processing_errors`; the upgrade guide has the command. Store and exchange custom fields marked visible on the storefront are now returned by the Store API, so review those two types in **Settings → Custom Fields**. Customer CSV imports now write `custom_field.*` columns. [#15437](https://github.com/spree/spree/pull/15437)
- **Invoices start switched off.** The upgrade creates empty tables. No business entity is created for you and automatic issuing is off. Code that reads `store.default_business_entity` must handle `nil`. [#15080](https://github.com/spree/spree/pull/15080)
- **Google feed.** A barcode or `gtin` custom field that is not a valid GTIN is no longer sent, and a product with several variants no longer copies its product-level `gtin` onto each one. Fill in each variant's barcode. [#15420](https://github.com/spree/spree/pull/15420)
- **Sample data.** A store that loaded the wholesale sample data on 6.0 may still have the demo buyer `wholesale@example.com` with a known password. Reset it, or erase the buyer, on any store other people can reach. [#15445](https://github.com/spree/spree/pull/15445)
- **Deprecated in 6.1.**
  - Admin API product `product_publications` → `publications`, removed in 6.6. [#15130](https://github.com/spree/spree/pull/15130)
  - Admin API collection `automatic` on write → ignored: a collection is automatic while it has `rules`. Removed from requests in 6.6. [#15130](https://github.com/spree/spree/pull/15130)
  - Admin API product `promotionable` and `Spree::Product#promotionable=` → a product or category promotion rule set to "none of these", on every promotion that should skip the product. Removed in 6.6. [#15285](https://github.com/spree/spree/pull/15285)
  - Admin API payment method types `installed` → `installed_count`, removed in 6.6. [#15110](https://github.com/spree/spree/pull/15110)
  - `Spree::Order#require_email` → `Spree::Order#email_required?`, removed in 6.4. [#15353](https://github.com/spree/spree/pull/15353)
  - `Spree::Import#attachment_file_content` → `csv_preview`, or `attachment.open` for the whole file. Removed in 6.4. [#15501](https://github.com/spree/spree/pull/15501)
  - Reading the `gateway.processing_errors` and `external.url` custom fields → `payment.gateway_processing_error_messages` and `media.external_url`. The fallback to the old fields is removed in 6.4. [#15437](https://github.com/spree/spree/pull/15437)
  - Custom fields on addresses, credit cards, newsletter subscribers, payments, payment sources, refunds and stock levels → the record's metadata, or register the type in your application. They are no longer offered in the dashboard and stop working in 6.6. [#15437](https://github.com/spree/spree/pull/15437)
  - A plain `string` passed to `setLocale`, `setCurrency` or `setCountry` of `@spree/sdk`, or as the currency of a money helper in `@spree/core` (`formatMoney`, `decimalPlaces` and the others) → a `LocaleCode`, `CurrencyCode` or `CountryCode`. The string signature is removed in 6.6. [#15495](https://github.com/spree/spree/pull/15495)
- **Removed in 6.1.**
  - Custom fields on channels, catalogs, tax exemption certificates, payment sessions and payment setup sessions. No definition could be created for them. Calling `custom_fields` or `set_custom_field` on one raises an error that names the replacement: metadata, or including `Spree::HasCustomFields` again in your application. [#15437](https://github.com/spree/spree/pull/15437)
  - Store API search conditions on the `collections` association, such as `q[collections_id_eq]` → `q[in_collection]`. [#15130](https://github.com/spree/spree/pull/15130)
  - `market_id`, `channel_id` and `currency` in `OrderUpdateParams` of `@spree/admin-sdk` → set them with `client.orders.create`. [#15517](https://github.com/spree/spree/pull/15517)
  - `field_type` and `resource_type` in `CustomFieldDefinitionUpdateParams` of `@spree/admin-sdk` → create a new definition. [#15089](https://github.com/spree/spree/pull/15089)
  - The `product_publications` field of the product form in `@spree/dashboard-core` → `publications`. A plugin that reads or writes that form field must use the new name. [#15130](https://github.com/spree/spree/pull/15130)
- **Upgrade guide:** [Upgrading to 6.1](https://spreecommerce.org/docs/developer/upgrades/6.0-to-6.1)

### 🛠 Developer experience

- **The Spree base image.** `ghcr.io/spree/spree-base:6` is an image Spree maintains, with Ruby, Node.js and the `spree` CLI. A project's Dockerfile is a few lines on top of it and gets operating system, Ruby and Node.js fixes by rebuilding. New projects from `create-spree-app` build on it. [#15214](https://github.com/spree/spree/pull/15214), [#15555](https://github.com/spree/spree/pull/15555)
- **The CLI works inside a deployed image.** On the base image, `spree migrate`, `spree task`, `spree upgrade`, `spree console`, `spree seed` and `spree exec` run in production the way they do on your machine. [#15554](https://github.com/spree/spree/pull/15554), [#15555](https://github.com/spree/spree/pull/15555)
- **`@spree/cli` 3.9.0.** `spree docs` searches the docs of the Spree version the project runs, without the network. `spree eject` keeps the current data, and `spree eject --fresh` starts empty as before. `spree api-key list` and `spree auth list` take `--json`. Without a terminal and without `--yes`, `spree upgrade` stops with an error that names the command to run. [#15400](https://github.com/spree/spree/pull/15400), [#15379](https://github.com/spree/spree/pull/15379), [#15376](https://github.com/spree/spree/pull/15376), [#15562](https://github.com/spree/spree/pull/15562)
- **`create-spree-app` 2.6.0.** New projects use pnpm 12, and the scaffolder runs pnpm through `npx` on a machine that has none. New pnpm projects install a Spree release on the day it is published. The generated `.dockerignore` leaves out `.env` files and the Rails key files. [#15482](https://github.com/spree/spree/pull/15482), [#15445](https://github.com/spree/spree/pull/15445), [#15562](https://github.com/spree/spree/pull/15562)
- **`image_processing` 2.x.** The 1.x line has two critical advisories and no fix. `spree_core` now requires `~> 2.2` and declares `ruby-vips`. Thumbnails can look slightly softer, because sharpening after a resize is off by default. [#15431](https://github.com/spree/spree/pull/15431)
- **Server-side storefronts.** A storefront that calls the Store API from its own server can send each shopper's address in `X-Spree-Buyer-IP` (`buyerIp` in `@spree/sdk`) on a server-side publishable key, so rate limits count shoppers separately. [#15490](https://github.com/spree/spree/pull/15490)
- **Payment gateways.** A gateway declares `unattended_payments_supported?` when it can charge a saved payment source with no buyer present, reports why a charge failed through `failure_kind`, and can remove a saved card at the provider with `remove_payment_source`. The Store API payment method returns `public_preferences`, which holds Stripe's publishable key. [#15442](https://github.com/spree/spree/pull/15442), [#15463](https://github.com/spree/spree/pull/15463), [#15406](https://github.com/spree/spree/pull/15406) by @mad-eel, [#15110](https://github.com/spree/spree/pull/15110)
- **Integrations.** An integration can keep a call log (`call_log?`, `log_call`), name the settings its connection check depends on (`connection_preferences`) and take over customer emails (`replaced_customer_emails`). Payout providers declare `sends_payouts?`. [#15377](https://github.com/spree/spree/pull/15377), [#15544](https://github.com/spree/spree/pull/15544), [#15128](https://github.com/spree/spree/pull/15128) by @mad-eel, [#15551](https://github.com/spree/spree/pull/15551)
- **API discovery.** `GET /api/v3` lists the Store, Admin and Seller APIs, each API serves its OpenAPI document at `/api/v3/<api>/openapi.yaml`, and responses carry `Link` headers to it. Every operation in the three OpenAPI files has an `operationId` and names its SDK call. The Store API reference shows where a guest's cart or order token is enough. [#15401](https://github.com/spree/spree/pull/15401), [#15405](https://github.com/spree/spree/pull/15405), [#15451](https://github.com/spree/spree/pull/15451)
- **SDKs made for editors and agents.** Each SDK package ships an `AGENTS.md`. `@spree/sdk` ships a typed guest checkout in `flows/checkout.ts`. SDK methods show an example and an API reference link on hover. [#15403](https://github.com/spree/spree/pull/15403), [#15404](https://github.com/spree/spree/pull/15404)
- **Stricter types.** The Zod schemas of the three SDKs check closed enums and country, currency and locale codes against their lists, so an unknown code fails to parse. An SDK built against an older list rejects a code added later. Country, currency and locale fields are typed as their code lists in the OpenAPI files and the generated types, and `PurchaseOrderEvent.status` is `PurchaseOrderStatus`. [#15481](https://github.com/spree/spree/pull/15481), [#15495](https://github.com/spree/spree/pull/15495), [#15503](https://github.com/spree/spree/pull/15503)
- **New in the Store API.** Variants return `barcode`. Orders return `manual_discounts`. Payments return `failure_category`. Carts, registration and the account accept `custom_fields`, and cart items accept `custom_fields` and a gift card `recipient`. [#15407](https://github.com/spree/spree/pull/15407), [#15518](https://github.com/spree/spree/pull/15518), [#15560](https://github.com/spree/spree/pull/15560), [#15347](https://github.com/spree/spree/pull/15347), [#15374](https://github.com/spree/spree/pull/15374), [#15091](https://github.com/spree/spree/pull/15091)
- **Clear errors for Spree 4 and 5 code.** `/api/v1` and `/api/v2` answer `410 Gone` and name the current APIs. A key of the wrong type, or sent as `Authorization: Bearer`, gets a message that says so. More removed Ruby names print a hint with the replacement, and the SDKs turn `per_page`, `include`, `orderToken` and `bearerToken` into type errors. [#15398](https://github.com/spree/spree/pull/15398), [#15399](https://github.com/spree/spree/pull/15399)
- **Generators.** `spree:model` and `spree:api_resource` give a multi-word model a prefix that can be read back from its IDs, and boolean columns default to `false`, or to `true` with `active:boolean{true}`. [#15423](https://github.com/spree/spree/pull/15423)
- **Lookups by code.** Channels, products and sellers are looked up by prefixed ID first and then by code or slug, so a channel code may contain an underscore. [#15461](https://github.com/spree/spree/pull/15461)
- **Dashboard plugins.** `@spree/dashboard-core` adds `ActivityTimeline` and `activityRegistry`, where a plugin registers its own timeline entries, `CustomFieldInput`, a `staleTime` option and `booleanStatuses` on resource tables. `@spree/dashboard-ui` adds `PaymentIcon`, `AddressBookList`, `StableLabel` and `EmptySkeleton`. [#15346](https://github.com/spree/spree/pull/15346), [#15437](https://github.com/spree/spree/pull/15437), [#15362](https://github.com/spree/spree/pull/15362) by @KacperMekarski, [#15377](https://github.com/spree/spree/pull/15377) by @mad-eel, [#15444](https://github.com/spree/spree/pull/15444), [#15428](https://github.com/spree/spree/pull/15428)
- **Imports.** Import files are capped at 100 MB by default (`SPREE_MAX_IMPORT_FILE_SIZE`), and large files are read from disk instead of memory. [#15501](https://github.com/spree/spree/pull/15501)
- **Catalogs are soft-deleted**, like the price lists they own. [#15396](https://github.com/spree/spree/pull/15396) by @KacperMekarski
- **Thumbnails.** `thumbnail_url` in the Admin and Seller APIs is a 256px image. The Store API still returns the original. [#15390](https://github.com/spree/spree/pull/15390)
- **`@spree/docs`.** The package ships the Admin and Seller OpenAPI files next to the Store one and no longer ships the API v2 pages. The root `CHANGELOG.md` now holds each release's notes and ships in the `spree` gem and in `@spree/docs`. [#15368](https://github.com/spree/spree/pull/15368), [#15364](https://github.com/spree/spree/pull/15364)
- Apps created with `create-spree-app` type-check with DOMPurify 3.5.1. [#15417](https://github.com/spree/spree/pull/15417)

### 📚 Documentation

- New guides for invoices: Invoices & Documents and Business Entities for merchants, Seller Invoices & Documents for sellers, and Invoices and Documents for the Store SDK. [#15080](https://github.com/spree/spree/pull/15080), [#15448](https://github.com/spree/spree/pull/15448)
- The Collections guide covers the ten rule types, hand-picked products in automatic collections and exclusions. [#15452](https://github.com/spree/spree/pull/15452), [#15462](https://github.com/spree/spree/pull/15462)
- The docs tell AI agents what is current: Spree 6 pages are marked as such, a hand-written skill file replaces the generated one, and a new page compares Spree 6 with Spree 4 and 5. The gem and SDK READMEs describe Spree 6. [#15368](https://github.com/spree/spree/pull/15368), [#15378](https://github.com/spree/spree/pull/15378), [#15381](https://github.com/spree/spree/pull/15381), [#15397](https://github.com/spree/spree/pull/15397)
- Spree 5 pages that duplicated current ones are gone, with redirects, and the rest carry a notice and are hidden from search engines. [#15384](https://github.com/spree/spree/pull/15384), [#15393](https://github.com/spree/spree/pull/15393)
- The developer tutorial now builds size guides instead of brands, and the products guide documents the brand as a product custom field. [#15421](https://github.com/spree/spree/pull/15421), [#15450](https://github.com/spree/spree/pull/15450), [#15426](https://github.com/spree/spree/pull/15426)
- New how-to for building a custom tax provider, and a longer Avalara guide. [#15377](https://github.com/spree/spree/pull/15377) by @mad-eel
- Next.js storefront: seller pages for marketplaces, serving images from a CDN with `SPREE_IMAGES_URL`, and adding a storefront language. [#15416](https://github.com/spree/spree/pull/15416), [#15436](https://github.com/spree/spree/pull/15436), [#15439](https://github.com/spree/spree/pull/15439), [#15455](https://github.com/spree/spree/pull/15455)
- Deployment: Prisma Postgres joins the managed PostgreSQL options, and the Docker and EC2 guides read secrets from a `.env` file instead of showing example values. [#15303](https://github.com/spree/spree/pull/15303) by @ankur-arch, [#15445](https://github.com/spree/spree/pull/15445)
- Security reports now go through GitHub's private vulnerability reporting. [#15541](https://github.com/spree/spree/pull/15541)
- The events guide documents the catalog and price list events, and the Taxes guide covers connecting a tax service. [#15430](https://github.com/spree/spree/pull/15430), [#15486](https://github.com/spree/spree/pull/15486), [#15549](https://github.com/spree/spree/pull/15549), [#15429](https://github.com/spree/spree/pull/15429)
- Broken links are repointed, removed URLs redirect, and the record counts on the custom fields and MCP tools pages are corrected. [#15386](https://github.com/spree/spree/pull/15386), [#15387](https://github.com/spree/spree/pull/15387), [#15466](https://github.com/spree/spree/pull/15466), [#15424](https://github.com/spree/spree/pull/15424)
- The README's logo and screenshots load again. [#15363](https://github.com/spree/spree/pull/15363), [#15366](https://github.com/spree/spree/pull/15366) by @mradfaber

---

### 📦 Package versions

| Package | Version |
| --- | --- |
| Spree gems | `6.1.0` |
| `@spree/sdk`, `@spree/admin-sdk`, `@spree/seller-sdk`, `@spree/core` | `6.1.0` |
| `@spree/dashboard`, `@spree/dashboard-core`, `@spree/dashboard-ui`, `@spree/seller-dashboard`, `@spree/dashboard-sentry` | `6.1.0` |
| `@spree/cli` | `3.9.1` |
| `create-spree-app` | `2.6.0` (unchanged) |

**Full Changelog:** https://github.com/spree/spree/compare/v6.0.7...v6.1.0

## 6.0.7 (2026-11-27)

A patch release that adds the Avalara AvaTax tax provider for Spree 6 and fixes checkout, gift card, invitation and payment problems. Store admins now get an email when someone creates an Admin API key. Order managers can take payments without access to Settings. The API reference now lists the response fields of every endpoint.

```bash
npx spree upgrade
```

---

### ✨ New features

- **Avalara AvaTax for Spree 6.** The new `spree_avalara` gem calculates sales tax and VAT with Avalara at checkout, files a tax document when an order is placed, voids it when the order is canceled, and credits returns, claims and exchanges. It also supports tax exemptions and lets you search Avalara's tax codes from a tax category. Install it with `spree add avalara`. [#14467](https://github.com/spree/spree/pull/14467) by @mad-eel, [#15329](https://github.com/spree/spree/pull/15329)
- **Alerts for new Admin API keys.** Every store admin gets an email when someone creates a secret API key, naming who created it and the IP address it came from, so an unexpected key is noticed quickly. The API keys page shows that IP address too. [#15295](https://github.com/spree/spree/pull/15295), [#15333](https://github.com/spree/spree/pull/15333)

### 🧭 Admin dashboard improvements

- **Order managers can take payments.** Staff with payment permissions but no access to Settings can now pick a payment method when adding a payment to an order. [#15306](https://github.com/spree/spree/pull/15306)
- **Changing an order's customer asks first.** Moving an open order to another customer now asks for confirmation. Any store credit or gift card from the first customer is taken off the order and returned to them. [#15307](https://github.com/spree/spree/pull/15307)

### 🐛 Bug fixes

- A cart can no longer change after its payment is taken, so a successful payment always places the order. [#15320](https://github.com/spree/spree/pull/15320)
- A refused payment attempt no longer cancels the shopper's open payment session. [#15319](https://github.com/spree/spree/pull/15319)
- Charging a saved Stripe card on a draft order works, and the Add payment dialog only offers cards saved with the chosen payment method. [#15302](https://github.com/spree/spree/pull/15302) by @ifizza
- An applied gift card stays on the cart when its items change. [#15337](https://github.com/spree/spree/pull/15337) by @mad-eel
- A gift card can no longer be applied to a placed order, and the order page no longer offers to. [#15245](https://github.com/spree/spree/pull/15245)
- Deleting a gift card that is applied to an open cart or draft order takes it off that order first. [#15296](https://github.com/spree/spree/pull/15296)
- Gift cards created in a batch now each send the `gift_card.created` webhook. [#15298](https://github.com/spree/spree/pull/15298)
- Placed orders keep their market, withdrawal period and return window after the market is deleted. [#15249](https://github.com/spree/spree/pull/15249)
- A canceled order that was waiting on stock now shows as canceled instead of backordered. [#15310](https://github.com/spree/spree/pull/15310)
- The confirmation email for a pickup order says where to collect it. [#15309](https://github.com/spree/spree/pull/15309)
- Removing a teammate also revokes their pending invitations, and the Staff page updates to match. [#15239](https://github.com/spree/spree/pull/15239)
- Resending an invitation extends its expiry, and an expired invitation is refused with a clear message. [#15308](https://github.com/spree/spree/pull/15308)
- Editing a stock location in the seller panel no longer turns customer pickup off. [#15240](https://github.com/spree/spree/pull/15240)
- Removing a stock location from a sales channel or a delivery profile is now recorded in the audit history. [#15305](https://github.com/spree/spree/pull/15305), [#15327](https://github.com/spree/spree/pull/15327) by @KacperMekarski
- Admins can choose the Full access and Read all scopes when creating an API key again. [#15341](https://github.com/spree/spree/pull/15341)
- Reports grouped by coupon code, and other groupings where some rows have no value, display again. Reports with an unusual filter value no longer fail. [#15323](https://github.com/spree/spree/pull/15323), [#15314](https://github.com/spree/spree/pull/15314)
- Images imported from an unreachable link are skipped, and a file that only pretends to be an image is refused, instead of failing the import. [#15317](https://github.com/spree/spree/pull/15317), [#15318](https://github.com/spree/spree/pull/15318), [#15321](https://github.com/spree/spree/pull/15321)
- Product listings of a store whose search index is not built yet no longer report errors. [#15315](https://github.com/spree/spree/pull/15315)

### 🛠 Developer experience

- **Two new migrations.** `spree_orders.fee_total` now defaults to zero, and orders with no fee total are filled in. `spree_api_keys` gains `created_by_ip_address`. `npx spree upgrade` installs and runs them; otherwise run `bin/rails spree:install:migrations db:migrate`. [#15313](https://github.com/spree/spree/pull/15313), [#15295](https://github.com/spree/spree/pull/15295)
- **Moving from 5.x AvaTax.** Stores on the 5.x `spree_avatax_official` extension replace it with `spree_avalara`. The gem's README and the Avalara integration guide cover the upgrade. [#14467](https://github.com/spree/spree/pull/14467) by @mad-eel
- **SDK type changes.** In `@spree/admin-sdk`, `auth.setupCountries()` returns `Country`, so read `iso` instead of `code`. The `SetupCountry` type is removed. In `@spree/sdk`, `companyInvitations.lookup()` takes `params` second and request options third. `company_name` and `store_name` on the lookup are deprecated in favour of `expand: ['company']` and are removed in 6.5. Reporting values are typed as the decimal strings the API sends. Many responses that were typed by hand are now generated, with their shape unchanged. [#15313](https://github.com/spree/spree/pull/15313), [#15323](https://github.com/spree/spree/pull/15323), [#15326](https://github.com/spree/spree/pull/15326)
- **New SDK features.** `@spree/admin-sdk` adds `taxProviders.taxCodes()`. Payment filters accept the `requested` status. Saved cards can be listed for one payment method. `Fulfillment` includes `pickup_location`. [#14467](https://github.com/spree/spree/pull/14467) by @mad-eel, [#15326](https://github.com/spree/spree/pull/15326), [#15309](https://github.com/spree/spree/pull/15309)
- The SDKs wait for a `Retry-After` header given as a date before retrying. [#15331](https://github.com/spree/spree/pull/15331) by @bardrop
- **More predictable API errors.** Validation errors report rejected values as prefixed IDs and short type names. Array or hash values in token, password, provider and currency parameters get a 4xx instead of a 500. Promotion rules, actions and customer addresses come back in a stable order. Requests the API rejects are no longer sent to your error tracker. A cart that cannot be completed answers with a readable `message` and the failing steps under `details`, instead of a Ruby hash in the message. [#14467](https://github.com/spree/spree/pull/14467) by @mad-eel, [#15324](https://github.com/spree/spree/pull/15324), [#15304](https://github.com/spree/spree/pull/15304), [#15325](https://github.com/spree/spree/pull/15325), [#15316](https://github.com/spree/spree/pull/15316)
- The CLI's own setup key no longer emails store admins about a new API key. [#15295](https://github.com/spree/spree/pull/15295)

### 📚 Documentation

- The Admin, Store and Seller API reference now lists the response fields of every endpoint, generated from the same serializers as the SDK types. [#15313](https://github.com/spree/spree/pull/15313), [#15326](https://github.com/spree/spree/pull/15326)
- New guide for the Avalara AvaTax integration on Spree 6. [#14467](https://github.com/spree/spree/pull/14467) by @mad-eel

---

### 📦 Package versions

| Package | Version |
| --- | --- |
| Spree gems | `6.0.7` |
| `@spree/sdk`, `@spree/admin-sdk`, `@spree/seller-sdk`, `@spree/core` | `6.0.7` |
| `@spree/dashboard`, `@spree/dashboard-core`, `@spree/dashboard-ui`, `@spree/seller-dashboard`, `@spree/dashboard-sentry` | `6.0.7` |
| `@spree/cli` | `3.8.2` |
| `create-spree-app` | `2.5.1` (unchanged) |

**Full Changelog:** https://github.com/spree/spree/compare/v6.0.6...v6.0.7

## 6.0.6 (2026-11-23)

A patch release that brings Adyen back to Spree 6 as a first-party payment provider, released with Spree like Stripe and PayPal. Payments can now wait for a provider to confirm a capture, void or refund, and the admin shows them as requested until it does. It also adds a `store.updated` webhook and fixes order payments, captures, emails, storefront filters and inventory screens.

```bash
npx spree upgrade
```

---

### ✨ New features

- **Adyen payments.** Cards, wallets and local payment methods through Adyen Drop-in, with saved cards, the store's capture setting and webhook-confirmed captures, cancellations and refunds. Saving the payment method sets up Adyen's webhook and keys for you. [#15271](https://github.com/spree/spree/pull/15271) by @mad-eel
- **Payments that wait for the provider.** When a provider accepts a capture, void or refund and confirms it later, the payment shows "Capture requested" or "Void requested" until the answer arrives, and its details list each refund with its status and, for a failed one, the provider's reason. Totals count only money the provider has confirmed. [#15271](https://github.com/spree/spree/pull/15271) by @mad-eel
- **`store.updated` webhook.** Sent each time the store's settings are saved, including a translation or the logo, so a storefront can refresh its cached store name, SEO fields and logo. [#15283](https://github.com/spree/spree/pull/15283)
- **Smarter report time ranges for agents.** The reporting agent tool picks an hour, day, week or month grain that fits the requested time range when none is given. [#15269](https://github.com/spree/spree/pull/15269)

### 🧭 Admin dashboard improvements

- **Inventory and purchase orders.** The Overdue and Past cancel-by filters work both ways, the Columns picker can show Cancel by, Overdue and Past cancel-by, a unit cost typed with a comma ("3,80") is read correctly in every browser, and Create transfer from an Inventory row lets you choose where the stock leaves from. [#15195](https://github.com/spree/spree/pull/15195) by @mad-eel
- **Save errors you can see.** Add discount, Add fee, Add payment, Split fulfillment, customer group and company members, stock levels and suppliers show why a save failed instead of doing nothing, and messages raised over a sheet or dialog now appear above it. [#15195](https://github.com/spree/spree/pull/15195) by @mad-eel
- **Gift card, discount code and store credit errors.** The dialogs show the reason a gift card, discount code or store credit payment was refused. [#15255](https://github.com/spree/spree/pull/15255) by @KacperMekarski
- **Card checks that did not run.** A payment's details show "Not available" instead of "Did not pass" when the address or security code check was never run by the card issuer. [#15265](https://github.com/spree/spree/pull/15265)
- **Order manager role.** Staff with the Order manager role template can find products to add to an order, and a role without access to products is told why the product search is disabled. [#15237](https://github.com/spree/spree/pull/15237)

### 🐛 Bug fixes

- Saving any store settings page keeps the default market's currency and language instead of switching them back to their setup values. [#15289](https://github.com/spree/spree/pull/15289)
- Several payments on one order no longer cancel each other, and a new payment defaults to what is left to pay. [#15242](https://github.com/spree/spree/pull/15242)
- A capture never takes more than the order still owes, and an authorization left over after a partial capture is reduced or voided to match. [#15287](https://github.com/spree/spree/pull/15287)
- Canceling an order paid by Stripe or PayPal keeps a captured payment completed, refunded or not. [#15248](https://github.com/spree/spree/pull/15248)
- A gift card that has been used can no longer have its amount or currency changed. [#15277](https://github.com/spree/spree/pull/15277)
- Storefront option filters such as Size count and list only variants a shopper can buy. [#14962](https://github.com/spree/spree/pull/14962) by @mad-eel
- Searching for "1", "t", "true" or "false" in variant pickers and the order and returns lists works. [#14955](https://github.com/spree/spree/pull/14955) by @mad-eel
- Filters are offered only for fields a record actually has, so filtering on one no longer fails. [#15188](https://github.com/spree/spree/pull/15188)
- Moving a category to the top level keeps its storefront address. [#15284](https://github.com/spree/spree/pull/15284)
- Changing an automatic collection's rule to another kind updates its products. [#15274](https://github.com/spree/spree/pull/15274)
- An approved seller product is listed on the store's default sales channel, so it shows on the storefront. [#15251](https://github.com/spree/spree/pull/15251)
- Copying a cart into a draft order keeps its purchase order number and document. [#15247](https://github.com/spree/spree/pull/15247)
- The products CSV export includes image URLs, so a re-import keeps product images. [#15243](https://github.com/spree/spree/pull/15243)
- The product Tax card lists a variant as having its own tax category only when it differs from the product's. [#15282](https://github.com/spree/spree/pull/15282)
- Reports that break promotion discounts down by product, seller or another dimension load. [#15254](https://github.com/spree/spree/pull/15254)
- The order confirmation email shows store credit, so its lines add up to the total. [#15275](https://github.com/spree/spree/pull/15275)
- The fulfillment email for an exchange names the replacement item that was shipped. [#15276](https://github.com/spree/spree/pull/15276)
- Return emails show the quantity and amount credited, not what was ordered. [#15270](https://github.com/spree/spree/pull/15270) by @ifizza
- Store logos in emails stay sharp. [#15268](https://github.com/spree/spree/pull/15268) by @ifizza
- Belarusian, Bulgarian and Russian translations no longer mix Latin letters into Cyrillic words. [#15281](https://github.com/spree/spree/pull/15281) by @bardrop

### ⬆️ Upgrading from 5.x

- Stores on Adyen can upgrade to Spree 6: add `spree_adyen` with `spree add adyen` (the 0.x gem does not run on Spree 6), then run the upgrade. The `migrate_adyen_payments` and `configure_adyen_gateways` steps move 5.x Adyen payments and webhooks to the 6.0 shape, and the Next.js storefront must be updated so Adyen sessions can be paid. See the [Adyen section of the upgrade guide](https://spreecommerce.org/docs/developer/upgrades/5.6-to-6.0). [#15271](https://github.com/spree/spree/pull/15271) by @mad-eel

### 🛠 Developer experience

- **Action needed on 6.0 stores:** this release adds a migration for capture and refund statuses. After `npx spree upgrade`, run `spree upgrade --step backfill_settlement_statuses` (or `STEP=backfill_settlement_statuses bundle exec rake spree:upgrade`) to mark existing captures and refunds completed. Totals read correctly until it runs. [#15271](https://github.com/spree/spree/pull/15271) by @mad-eel
- A custom payment gateway can answer that a capture, void or refund was requested and report the outcome later by webhook; the payments guide describes the contract. Six new webhook events (`payment.capture_requested`, `payment.capture_failed`, `payment.void_requested`, `payment.void_failed`, `refund.requested`, `refund.failed`) are typed in `@spree/sdk`, and saved cards name their `payment_method_id`. [#15271](https://github.com/spree/spree/pull/15271) by @mad-eel
- `spree add adyen` installs `spree_adyen` at the project's Spree version, and new projects from spree-starter include it. [#15271](https://github.com/spree/spree/pull/15271)
- `spree_api` requires Typelizer 0.15, and the OpenAPI references describe cart requirements and warnings, product filters and id lists in full. `CheckoutRequirement` in `@spree/sdk` gains `code`. [#15256](https://github.com/spree/spree/pull/15256), [#15258](https://github.com/spree/spree/pull/15258)
- `spree_core` excludes `regexp_parser` 2.13.2, which breaks `json_schemer` at boot. [#15254](https://github.com/spree/spree/pull/15254)
- Every npm package ships its `CHANGELOG.md`. [#15236](https://github.com/spree/spree/pull/15236)

### 📚 Documentation

- The Adyen guide is rewritten for Spree 6, including the Customer Area settings to turn on. [#15271](https://github.com/spree/spree/pull/15271) by @mad-eel
- The Shopify integration guide asks you to allowlist your servers' outbound IP addresses. [#15232](https://github.com/spree/spree/pull/15232) by @KacperMekarski
- Fixed dead links to the seeds folder and the Stimulus docs. [#15263](https://github.com/spree/spree/pull/15263) by @farisbasha
- The docs logo links to spreecommerce.org, and the old vendor onboarding page redirects to seller onboarding. [#15279](https://github.com/spree/spree/pull/15279)

---

### 📦 Package versions

| Package | Version |
| --- | --- |
| Spree gems | `6.0.6` |
| `@spree/sdk`, `@spree/admin-sdk`, `@spree/seller-sdk`, `@spree/core` | `6.0.6` |
| `@spree/dashboard`, `@spree/dashboard-core`, `@spree/dashboard-ui`, `@spree/seller-dashboard`, `@spree/dashboard-sentry` | `6.0.6` |
| `@spree/cli` | `3.8.1` |
| `create-spree-app` | `2.5.1` |

**Full Changelog:** https://github.com/spree/spree/compare/v6.0.5...v6.0.6

## 6.0.5 (2026-11-16)

A patch release with marketplace, dashboard and search fixes. Sellers can now build variants from the marketplace's option types, resource tables sort by clicking a column header, and stores whose language differs from the application's get working search and product exports again. The dashboard can now report its errors to Sentry, and the CLI keeps new projects' docs and agent skills matched to their Spree version.

```bash
npx spree upgrade
```

---

### ✨ New features

- **Variants from the marketplace's option types.** Sellers can now pick the marketplace's option types and values, such as size and colour, to build variants in the seller panel, and a product type offers its option types on a new listing. Adding new option types or values stays with the marketplace, and the Seller API and seller imports now refuse values the store does not have. [#15219](https://github.com/spree/spree/pull/15219)
- **Error tracking for the dashboard and seller panel.** The new `@spree/dashboard-sentry` package sends admin dashboard and seller panel errors to Sentry with one `initDashboardSentry({ dsn })` call. The seller panel now shows the same error screen with a retry button as the admin dashboard. [#15220](https://github.com/spree/spree/pull/15220)
- **Store logo and social accounts in the Store API.** The current store now returns its logo, meta keywords, Facebook, X and Instagram accounts and customer support email, so a storefront can read them from the API instead of environment variables. [#15216](https://github.com/spree/spree/pull/15216)

### 🧭 Admin dashboard improvements

- **Sort by clicking a column header.** Resource tables sort by a sortable column when you click its header; a second click flips the direction, and the header shows the current one. [#15230](https://github.com/spree/spree/pull/15230)
- **Store logo, meta keywords and social media in Store settings.** Store settings gains a logo upload, a meta keywords field in the search engine listing and a Social media card for Facebook, X and Instagram. [#15216](https://github.com/spree/spree/pull/15216)

### 🐛 Bug fixes

- The products list's SKU column shows each product's SKU again instead of "—". [#15218](https://github.com/spree/spree/pull/15218)
- Search results and product CSV exports include product names and descriptions for a store whose language differs from the application's default. [#15226](https://github.com/spree/spree/pull/15226)
- Product updates, imports and sample data no longer overload Meilisearch with "Too Many Requests" errors, so the search index keeps up with every change. [#15207](https://github.com/spree/spree/pull/15207), [#15224](https://github.com/spree/spree/pull/15224)
- The Store API cart accepts the extra cart attributes an extension registers. [#15210](https://github.com/spree/spree/pull/15210)
- OAuth apps that redirect to `http://localhost` are authorized on any port, as they already were on `127.0.0.1`. [#15212](https://github.com/spree/spree/pull/15212)

### 🛠 Developer experience

- `spree_core` now requires Doorkeeper `~> 6.0.0.rc3`. Doorkeeper rc3 refuses out-of-band redirect URIs (`urn:ietf:wg:oauth:2.0:oob`), so an OAuth app registered with one stops authorizing; give it a real redirect URI. [#15212](https://github.com/spree/spree/pull/15212)
- Calling a Ruby API that Spree 6.0 removed now names its replacement and links the upgrade guide in the error. The full list is in [Removed APIs](https://spreecommerce.org/docs/developer/upgrades/removed-apis). [#15197](https://github.com/spree/spree/pull/15197)
- Deprecated Ruby APIs now keep working until 6.3, and deprecated Store API fields, request names and webhook event names until 6.5, instead of being removed in 6.1. [#15221](https://github.com/spree/spree/pull/15221)
- `@spree/cli` 3.8.0: [#15196](https://github.com/spree/spree/pull/15196), [#15202](https://github.com/spree/spree/pull/15202), [#15205](https://github.com/spree/spree/pull/15205), [#15209](https://github.com/spree/spree/pull/15209), [#15215](https://github.com/spree/spree/pull/15215)
  - `spree generate` ejects a project still on the prebuilt image after asking, and prints a short summary of what changed and what to run next (`--verbose` for the full output).
  - `spree upgrade` and `spree add ai` install `@spree/docs` and the agent skills that match the server's Spree version.
  - `spree init` starts from images already on the machine when pulling fails, and `spree init --detach` exits once setup is done, for scripted installs.
  - `spree dev` and `spree init` stop the dashboard dev server when the terminal closes.
- `create-spree-app` 2.5.0: new projects depend on `@spree/docs` on the Spree major instead of `latest`, and Ctrl+C during setup prints what to do next. [#15205](https://github.com/spree/spree/pull/15205), [#15215](https://github.com/spree/spree/pull/15215)

### 📚 Documentation

- New guide to extending Spree without Ruby, including configuring the Docker image with environment variables, and a section on event delivery guarantees. [#15201](https://github.com/spree/spree/pull/15201), [#15208](https://github.com/spree/spree/pull/15208)
- Initializer examples for extra permitted attributes now use `Rails.application.config.to_prepare`, so they no longer fail at boot. The purchase-limit hook example and the SDK's guest cart token samples are fixed too. [#15210](https://github.com/spree/spree/pull/15210)
- Secret key docs say a key's access is limited to its scopes, the MCP overview links the tool reference instead of a stale count, and `Spree::Subscriber` examples implement `handle`. [#15204](https://github.com/spree/spree/pull/15204), [#15199](https://github.com/spree/spree/pull/15199)
- The README and npm package descriptions now introduce Spree as a headless commerce platform. [#15200](https://github.com/spree/spree/pull/15200)

---

### 📦 Package versions

| Package | Version |
| --- | --- |
| Spree gems | `6.0.5` |
| `@spree/sdk`, `@spree/admin-sdk`, `@spree/seller-sdk`, `@spree/core` | `6.0.5` |
| `@spree/dashboard`, `@spree/dashboard-core`, `@spree/dashboard-ui`, `@spree/seller-dashboard`, `@spree/dashboard-sentry` | `6.0.5` |
| `@spree/cli` | `3.8.0` |
| `create-spree-app` | `2.5.0` |

**Full Changelog:** https://github.com/spree/spree/compare/v6.0.4...v6.0.5

## 6.0.4 (2026-11-12)

Spree 6.0.4 is a patch release with a refreshed admin dashboard and seller panel, a richer seller page for marketplace operators, and built-in diagnostics for bug reports. It also fixes a set of checkout completion races, draft order totals, and email lookups in apps that encrypt emails.

```bash
npx spree upgrade
```

---

### ✨ New features

- **Diagnostics and Send feedback.** Settings → System info shows an anonymised report of versions, runtime, infrastructure, changed settings and recent errors, and Send feedback in the account menu opens a bug report with it attached. Developers get View as JSON with Copy as curl on detail pages and a request inspector (Ctrl/Cmd+Shift+D). [#15176](https://github.com/spree/spree/pull/15176)
- **Seller page for operators.** The admin seller page shows the last 30 days of sales and commission, orders still to fulfill and products in review, with the seller's products and orders as full lists. Every section edits in place, including the returns address and holiday mode. [#15177](https://github.com/spree/spree/pull/15177)
- **Approve sellers without onboarding.** Operators can approve a pending or invited seller directly, for example a seller they set up on a vendor's behalf, by overriding the requirements. [#15187](https://github.com/spree/spree/pull/15187)
- **Team invitations for active sellers.** Operators can add people to the team of a seller that is already approved. [#15170](https://github.com/spree/spree/pull/15170)
- **Seller panel settings.** Sellers get Settings → General (contact details, addresses, holiday mode), Profile (what shoppers see) and Taxes, each as one simple form page. The Complete profile step no longer requires a contact email unless the operator turns that on. [#15190](https://github.com/spree/spree/pull/15190) [#15191](https://github.com/spree/spree/pull/15191)
- **Stock adjustment reasons.** Bulk stock updates can carry a reason such as received, damaged or count, shown in the stock history. [#15138](https://github.com/spree/spree/pull/15138)
- **Category and collection events.** Adding a product to, or removing it from, a category or collection publishes an event that webhooks can subscribe to. [#15104](https://github.com/spree/spree/pull/15104) by @KacperMekarski

### 🧭 Admin dashboard improvements

- **A refreshed look.** The admin dashboard and seller panel use the Inter font, a neutral palette with a near-black dark theme, lighter list tables with a compact density option, and order pages organised into sections. [#15136](https://github.com/spree/spree/pull/15136)
- **Media library.** A large media dialog with search, filters, upload, grid or list view and sorting, a full-screen media editor, and images picked per variant. Sellers can remove images from their products. [#15136](https://github.com/spree/spree/pull/15136)
- **New pages and pickers.** Supplier and customer group pages, one customer picker with Add new customer everywhere, adding company members from existing customers, own and seller tabs on stock locations, and out of stock and low stock filters across all locations. [#15136](https://github.com/spree/spree/pull/15136)
- **Settings pages.** Payments, storefront and store settings have their own pages, and the settings menu sits beside the main navigation. [#15136](https://github.com/spree/spree/pull/15136)
- **Missing price warning.** An active product warns when shoppers paying in a currency cannot see it because it has no price there. [#15165](https://github.com/spree/spree/pull/15165)
- **Table search option.** Lists that cannot search by free text no longer show a search box. [#15164](https://github.com/spree/spree/pull/15164) by @KacperMekarski

### 🐛 Bug fixes

- Removing a line from a draft order updates its totals and quantity. [#15179](https://github.com/spree/spree/pull/15179)
- Sign-in, staff invitations, order search and personal data export work in apps that encrypt customer emails. [#15123](https://github.com/spree/spree/pull/15123)
- A cart holding the last units in stock completes checkout instead of failing on its own reservation. [#15157](https://github.com/spree/spree/pull/15157) by @beobungbu
- A cart cannot be deleted or have items added while its checkout is completing. [#15147](https://github.com/spree/spree/pull/15147) by @beobungbu [#15169](https://github.com/spree/spree/pull/15169)
- A payment webhook that fails to settle an order retries instead of leaving a charged buyer without an order. [#15133](https://github.com/spree/spree/pull/15133)
- Store credit uses the order's own store payment method. [#15151](https://github.com/spree/spree/pull/15151) by @beobungbu
- Repeating a request with the same idempotency key but a different query is treated as a different request. [#15149](https://github.com/spree/spree/pull/15149) by @beobungbu
- The Store SDK works in native apps that have a `window` but no `location`. [#15145](https://github.com/spree/spree/pull/15145) by @beobungbu
- Newsletter sign-up matches a signed-in customer whatever the case or spacing of the email. [#15158](https://github.com/spree/spree/pull/15158)
- Product image imports from a URL save again. [#15162](https://github.com/spree/spree/pull/15162)
- A stock change with a reason longer than 255 characters is refused with a clear error instead of failing. [#15139](https://github.com/spree/spree/pull/15139)
- The product filters endpoint works again with Meilisearch search. [#15173](https://github.com/spree/spree/pull/15173) [#15175](https://github.com/spree/spree/pull/15175)
- AI agents can list every record instead of the first 25, sort newest first, search records under a parent such as an order's claims, and use exports, imports and price column mapping with the right permissions. [#15135](https://github.com/spree/spree/pull/15135) [#15184](https://github.com/spree/spree/pull/15184) [#15137](https://github.com/spree/spree/pull/15137) [#15134](https://github.com/spree/spree/pull/15134)

### ⬆️ Upgrading from 5.6

- The stock level unique index migrations run on MariaDB. MySQL 8 databases that already ran them are unaffected. [#15141](https://github.com/spree/spree/pull/15141)

### 🛠 Developer experience

- **`spree upgrade` updates agent skills.** When a project uses the Spree agent skills, `spree upgrade` offers to update them to the newest versions. [#15171](https://github.com/spree/spree/pull/15171)
- **`spree info`.** Prints the diagnostics report for a bug report; `--issue` opens a GitHub issue with it filled in. [#15176](https://github.com/spree/spree/pull/15176)
- **`spree sdk generate`.** Handles endpoints nested under SDK resources, inline response schemas and renamed methods. [#15127](https://github.com/spree/spree/pull/15127)
- **Peer dependencies.** The dashboard packages accept i18next 27 and react-i18next 18, and require `@tanstack/react-router` 1.170.46 or later. [#15181](https://github.com/spree/spree/pull/15181) [#15183](https://github.com/spree/spree/pull/15183)
- **API additions.** Order line items carry `product_id`; Admin media can be filtered and sorted by file name and size; company members can be added by `customer_id`; the Seller API can delete product media and set `holiday_mode_until`. [#15136](https://github.com/spree/spree/pull/15136) [#15190](https://github.com/spree/spree/pull/15190)
- **Dashboard plugin components.** `@spree/dashboard-ui` adds `Section`, `StatItem`, `ProductIdentity`, `CurrencyLabel` and `DateRangePanel`; `@spree/dashboard-core` adds `useTableDensity`, embeddable `ResourceTable` lists, `ReadRow` and `ResourceImageField`. The `container` card variant is deprecated. [#15136](https://github.com/spree/spree/pull/15136) [#15177](https://github.com/spree/spree/pull/15177) [#15190](https://github.com/spree/spree/pull/15190)

### 📚 Documentation

- The MCP server README describes OAuth sign-in, and the SDK filter examples send working Ransack parameters. [#15126](https://github.com/spree/spree/pull/15126)
- The Shopify integration guide lists the access scopes and API version it needs. [#15182](https://github.com/spree/spree/pull/15182) by @KacperMekarski

---

### 📦 Package versions

| Package | Version |
| --- | --- |
| Spree gems | `6.0.4` |
| `@spree/sdk`, `@spree/admin-sdk`, `@spree/seller-sdk`, `@spree/core` | `6.0.4` |
| `@spree/dashboard`, `@spree/dashboard-core`, `@spree/dashboard-ui`, `@spree/seller-dashboard` | `6.0.4` |
| `@spree/cli` | `3.7.0` |
| `create-spree-app` | `2.4.2` (unchanged) |

**Full Changelog:** https://github.com/spree/spree/compare/v6.0.3...v6.0.4

## 6.0.3 (2026-11-05)

A patch release for Spree 6.0. PayPal is back as an official payment provider that ships with Spree, AI agents connected to your store can now run every back-office action the Admin API offers, product lists show stock totals, and saving a product no longer drops categories or tags added elsewhere.

```bash
npx spree upgrade
```

---

### ✨ New features

- **PayPal for Spree 6.** The `spree_paypal_checkout` gem now ships with Spree at the same version. It offers PayPal, Pay Later, Venmo and guest card payments in PayPal's window, honors your capture setting, and registers its own webhooks, so you only enter a client id and secret. Add it with `spree add paypal`. [#15031](https://github.com/spree/spree/pull/15031) by @mad-eel
- **AI agents can run every back-office action.** Agents connected through the MCP server or the dashboard assistant can now approve returns, claims and exchanges, clone products, resend invitations and run every other Admin API action, with no extra setup. They can also reach records nested under another one, such as an order's items or a promotion's rules, and set up promotions with rules and actions. [#15086](https://github.com/spree/spree/pull/15086) [#15094](https://github.com/spree/spree/pull/15094) [#15079](https://github.com/spree/spree/pull/15079)
- **Agents ask for approval only where it matters.** Uploading a file, starting an import or creating an export is no longer flagged as destructive, so agent apps can treat them as safe while still asking before deletes, refunds and other changes. [#15107](https://github.com/spree/spree/pull/15107)
- **Activate, archive or draft one product through the API.** New Admin API endpoints move a single product's status and send the matching product event, so webhook subscribers hear about the change. [#15092](https://github.com/spree/spree/pull/15092)

### 🧭 Admin dashboard improvements

- **Stock totals on product lists.** The admin products list and the seller panel's products list show each product's units in stock across all its variants. The Admin and Seller APIs return the same figure as `total_on_hand`. [#15106](https://github.com/spree/spree/pull/15106) [#15109](https://github.com/spree/spree/pull/15109)
- **Category mapper preview.** The Sellers section shows where the Spree Enterprise page for mapping each seller's own categories to your marketplace's categories will appear once installed. [#15111](https://github.com/spree/spree/pull/15111) by @mad-eel

### 🐛 Bug fixes

- Saving a product keeps the categories, collections and tags added after the page was opened, from another tab, a bulk action or an import. [#15111](https://github.com/spree/spree/pull/15111) by @mad-eel
- The admin dashboard works when opened over plain HTTP at an address other than `localhost`, such as a server's IP address; saving no longer fails with "crypto.randomUUID is not a function". [#15087](https://github.com/spree/spree/pull/15087)
- A signed-in customer subscribing to the newsletter with their own email in different letter case is subscribed straight away, without a confirmation email. [#15115](https://github.com/spree/spree/pull/15115)
- Changing a product's status from two places at once sends one product event, not two. [#15097](https://github.com/spree/spree/pull/15097)
- The translations dialog keeps the paragraphs and line breaks of the original text. [#15066](https://github.com/spree/spree/pull/15066)
- Addresses keep the original letter case of their company name when the app encrypts that field. [#15102](https://github.com/spree/spree/pull/15102) by @mad-eel
- Removing a product from carts no longer fails for a cart that was checked out in the meantime. [#15082](https://github.com/spree/spree/pull/15082)
- An address the geocoder cannot find is reported as a warning instead of an error. [#15100](https://github.com/spree/spree/pull/15100)

### ⬆️ Upgrading from 5.6

- Stores that take PayPal on 5.6 can now upgrade to 6.0. The 5.6 → 6.0 upgrade adds two optional steps: `migrate_paypal_payments` gives existing PayPal payments the 6.0 shape, and `register_paypal_webhooks` sets up each payment method's webhook. A store already on 6.0 runs them by name with `spree upgrade --step <name>`; the [PayPal section of the upgrade guide](https://spreecommerce.org/docs/developer/upgrades/5.6-to-6.0) has the details. [#15031](https://github.com/spree/spree/pull/15031) by @mad-eel

### 🛠 Developer experience

- **Typelizer 0.14.** `spree_api` now requires Typelizer `~> 0.14.0`. Update it together with Spree (`bundle update spree typelizer` if you update by hand). Typelizer no longer reads `DISABLE_TYPELIZER` or `ENABLE_TYPELIZER`; Spree sets the new `TYPELIZER` switch itself, so remove the old variables. [#15114](https://github.com/spree/spree/pull/15114)
- **Ruby 4.0.** `spree_core` now depends on `ostruct`, so apps on Ruby 4.0 boot without adding it themselves. [#15099](https://github.com/spree/spree/pull/15099)
- **SDK extensions.** `client.extend()` with `defineStoreExtension`, `defineAdminExtension` or `defineSellerExtension` adds a typed namespace for an extension's own endpoints to an SDK client, sharing its auth, locale and retries. The new `spree sdk generate` command in `@spree/cli` writes that client from the extension's OpenAPI document. [#15113](https://github.com/spree/spree/pull/15113)
- **Document an extension's Admin API.** The rswag helpers now ship in `spree_api` (`Spree::Api::TestingSupport::Openapi.configure`, `admin_operation`), and `rake spree:openapi:generate` writes an extension's own `openapi/admin.yaml` with only its own filter tables. Its operations become agent tools like core's. [#15095](https://github.com/spree/spree/pull/15095) [#15116](https://github.com/spree/spree/pull/15116)
- **Extension hooks.** `Spree::Dependencies.register` lets an extension put its own workflows behind a key a store can swap; `Spree.cart_copiers` copies an extension's cart records onto the order a cart becomes; and the `orders.complete.validate` hook can refuse an order's placement under its row lock. [#15112](https://github.com/spree/spree/pull/15112) [#15078](https://github.com/spree/spree/pull/15078) [#15075](https://github.com/spree/spree/pull/15075)
- **`spree add paypal`** installs `spree_paypal_checkout` at your project's Spree version or newer. This is the first Spree 6 release of the gem, so a project on 6.0.0 to 6.0.2 upgrades Spree to 6.0.3 first. [#15031](https://github.com/spree/spree/pull/15031) by @mad-eel

### 📚 Documentation

- The Docker deployment guide explains how published ports bypass host firewalls and how to keep the database and cache private, and mounts the Postgres 18 data volume where the image expects it. [#15088](https://github.com/spree/spree/pull/15088) [#15081](https://github.com/spree/spree/pull/15081)
- The Admin API reference documents ten more actions, payments' `can_void` and `can_capture`, and the digital link endpoint. [#15093](https://github.com/spree/spree/pull/15093) [#15072](https://github.com/spree/spree/pull/15072)

---

### 📦 Package versions

| Package | Version |
| --- | --- |
| Spree gems | `6.0.3` |
| `@spree/sdk`, `@spree/admin-sdk`, `@spree/seller-sdk`, `@spree/core` | `6.0.3` |
| `@spree/dashboard`, `@spree/dashboard-core`, `@spree/dashboard-ui`, `@spree/seller-dashboard` | `6.0.3` |
| `@spree/cli` | `3.6.3` |
| `create-spree-app` | `2.4.2` (unchanged) |

**Full Changelog:** https://github.com/spree/spree/compare/v6.0.2...v6.0.3

## 6.0.2 (2026-11-02)

This patch release fixes bugs found after 6.0.1 in promotions, payments and the 5.6 → 6.0 upgrade path. It also shows staff sessions in the dashboard, adds Vietnamese translations and makes dashboard installs much smaller.

```bash
npx spree upgrade
```

---

### ✨ New features

- **Staff status, activity and sessions.** The staff settings page shows whether each member is active, locked or deactivated and when they were last active. A new "View details" sheet lists when they joined, who invited them and their signed-in sessions with browser, IP address and last use. [#15040](https://github.com/spree/spree/pull/15040)
- **Vietnamese translations** for the admin dashboard and the seller panel. [#15051](https://github.com/spree/spree/pull/15051) by @buithehien1991
- **Order pages for plugins.** `@spree/dashboard/orders` exports the order page's building blocks (`useOrderItemsEditor`, the items table, the add-line-item dialog, totals and the order cards) so plugins can build their own order pages. [#15067](https://github.com/spree/spree/pull/15067)
- **Clearer promotion item-total rules.** The comparison is a translated choice instead of an operator token, and legacy values are mapped to the matching choice. [#15053](https://github.com/spree/spree/pull/15053) by @laaichiu

### 🐛 Bug fixes

- Deleting a promotion that open carts had applied no longer breaks those carts. A new `spree:remove_orphan_order_promotions` task cleans up rows left by earlier deletes. [#15056](https://github.com/spree/spree/pull/15056)
- Applying a coupon to a cart no longer fails when the promotion creates item adjustments and has a usage limit. [#15045](https://github.com/spree/spree/pull/15045) by @MatthewKennedy
- The Admin API orders list no longer returns a 500 for a non-text `q[search]` value. [#15065](https://github.com/spree/spree/pull/15065)
- Void is no longer offered on captured payments the gateway cannot void, such as Stripe. Admin API payments now return `can_void` and `can_capture`. [#15057](https://github.com/spree/spree/pull/15057)
- Payment webhook URLs are built with a scheme again. [#15058](https://github.com/spree/spree/pull/15058)
- Stock reservation no longer crashes when a stock level is deleted during checkout. [#15054](https://github.com/spree/spree/pull/15054)
- A buyer can save the same payment source in two stores, or after a payment method was deleted and recreated. [#15020](https://github.com/spree/spree/pull/15020) by @KacperMekarski
- Re-importing a products CSV no longer leaves orphaned option value rows that block later imports. A migration removes existing orphans. [#15035](https://github.com/spree/spree/pull/15035)
- Claude Code can connect to the admin MCP server on a production store: `http://localhost:<port>` redirect URIs are accepted and the Claude preset registers Claude Code's callback. [#15043](https://github.com/spree/spree/pull/15043), [#15052](https://github.com/spree/spree/pull/15052)
- The admin MCP server's create, update and delete tools now work on installs from the published gems. [#15038](https://github.com/spree/spree/pull/15038)

### ⬆️ Upgrading from 5.6

- Delivery method zones survive the 6.0 upgrade migration, including methods without a store. [#15060](https://github.com/spree/spree/pull/15060)
- `spree:migrate_shipping_to_delivery` renames legacy shipping calculators to `Spree::DeliveryMethod`. [#15059](https://github.com/spree/spree/pull/15059)
- Stores that already upgraded to 6.0.0 or 6.0.1 should re-run `spree:migrate_shipping_to_delivery`; it is idempotent and warns about delivery methods still without a zone.

### 🛠 Developer experience

- `spree_core` now requires Alba 4. `spree upgrade` and `bundle update spree` move it along; apps with their own serializers should check the [upgrade guide](https://spreecommerce.org/docs/developer/upgrades/5.6-to-6.0). [#15028](https://github.com/spree/spree/pull/15028)
- `spree_core` no longer depends on `safely_block`, `benchmark`, `rexml` or `highline`. Add any of them to your Gemfile if your app used them through Spree. [#15021](https://github.com/spree/spree/pull/15021), [#15018](https://github.com/spree/spree/pull/15018)
- Dashboard installs are smaller: `@spree/dashboard-ui` no longer pulls in the shadcn CLI, the command palette runs on Base UI instead of `cmdk` and Radix, and release notes render GitHub's HTML instead of a markdown parser. The `Command` component drops the `cmdk`-only `filter`, `loop`, `value` and `onValueChange` props. [#15026](https://github.com/spree/spree/pull/15026), [#15029](https://github.com/spree/spree/pull/15029), [#15032](https://github.com/spree/spree/pull/15032), [#15022](https://github.com/spree/spree/pull/15022)
- `pnpm install` on a fresh clone of the monorepo builds the CLI and links the `spree` command. [#15063](https://github.com/spree/spree/pull/15063)
- The Rails app template is up to date for Spree 6, and test apps raise unexpected errors instead of rendering 500 pages. [#15018](https://github.com/spree/spree/pull/15018), [#15017](https://github.com/spree/spree/pull/15017) by @bhtabor, [#15019](https://github.com/spree/spree/pull/15019)

---

### 📦 Package versions

| Package | Version |
| --- | --- |
| Spree gems | `6.0.2` |
| `@spree/sdk`, `@spree/admin-sdk`, `@spree/seller-sdk`, `@spree/core` | `6.0.2` |
| `@spree/dashboard`, `@spree/dashboard-core`, `@spree/dashboard-ui`, `@spree/seller-dashboard` | `6.0.2` |
| `@spree/cli` | `3.6.2` |
| `create-spree-app` | `2.4.2` (unchanged) |

**Full Changelog:** https://github.com/spree/spree/compare/v6.0.1...v6.0.2

## 6.0.1 (2026-10-29)

This is the first patch release for Spree 6.0. It adds new store features, makes the admin dashboard easier to work with, adds Japanese translations, and fixes several bugs found after launch.

```bash
npx spree upgrade
```

---

### ✨ New features

- **Localized storefront SEO settings.** Merchants can edit the store's SEO title and meta description on Store Settings and translate them into each supported language. [#14997](https://github.com/spree/spree/pull/14997)
- **Custom fields in the Store API.** Records that can carry custom fields now return them with `expand: ['custom_fields']`. The Store API returns only fields marked as visible on the storefront. [#14996](https://github.com/spree/spree/pull/14996)
- **Stripe transfer reversals on refund.** Refunding a marketplace order now reverses the matching Stripe transfer to the seller. [#15000](https://github.com/spree/spree/pull/15000)
- **Japanese translations** for the admin dashboard and the seller panel. [#15012](https://github.com/spree/spree/pull/15012)

### 🧭 Admin dashboard improvements

- **Metadata on every record.** Detail pages end with collapsible Custom fields and Metadata cards. Records listed inside other pages, such as payments, fulfillments and returns, get a "View metadata" item in their row menu. [#15004](https://github.com/spree/spree/pull/15004)
- **External references.** The keys an ERP, PIM or CRM uses for a record now appear in the Metadata card, each with a copy button. [#15006](https://github.com/spree/spree/pull/15006)
- **Faster list filters.** Filters use checkboxes, an "Only" shortcut on each value, status colours, and chips you can click to edit the filter. [#15007](https://github.com/spree/spree/pull/15007)
- **Getting Started checklist.** Store setup moved from a nav entry to a sidebar card that can be minimized. It shows progress and links each step to where it is done. [#15010](https://github.com/spree/spree/pull/15010)
- **Standard time zones and admin languages.** Store time zones now use IANA names and admin languages use ISO codes. The Store Settings time zone picker is fixed. [#15001](https://github.com/spree/spree/pull/15001)

### 🐛 Bug fixes

- Stock is now allocated from a warehouse that can deliver the order, rather than from one that can't. [#14986](https://github.com/spree/spree/pull/14986) by @mad-eel
- Accepting an invitation while signed in now works in both the admin dashboard and the seller panel. [#15015](https://github.com/spree/spree/pull/15015)

### 🛠 Developer experience

- `spree` CLI and `create-spree-app` now explain Docker network exhaustion and busy mail ports, and say how to fix them. [#14989](https://github.com/spree/spree/pull/14989)

### 📚 Documentation

- Rewrote the Marketplace, Sellers and Catalogs user guides. [#15003](https://github.com/spree/spree/pull/15003) by @jaburghes
- Documented the Node.js and npm requirements and added npm troubleshooting. [#14998](https://github.com/spree/spree/pull/14998)

---

### 📦 Package versions

| Package | Version |
| --- | --- |
| Spree gems | `6.0.1` |
| `@spree/sdk`, `@spree/admin-sdk`, `@spree/seller-sdk`, `@spree/core` | `6.0.1` |
| `@spree/dashboard`, `@spree/dashboard-core`, `@spree/dashboard-ui`, `@spree/seller-dashboard` | `6.0.1` |
| `@spree/cli` | `3.6.1` |
| `create-spree-app` | `2.4.2` |

**Full Changelog:** https://github.com/spree/spree/compare/v6.0.0...v6.0.1

## 6.0.0 (2026-10-27)

Spree 6.0 is a complete redesign and rewrite of Spree Core. It's the biggest Spree release yet!

### Marketplace & Multi-Vendor

Run, manage, and monitor your marketplace on Spree Commerce:

* Invite [sellers](https://spreecommerce.org/docs/developer/core-concepts/sellers), onboard them, approve or suspend them
* Decide what a seller must do before they can trade — accept terms, add a returns address, connect a bank account, upload a business registration
* [Commission](https://spreecommerce.org/docs/developer/core-concepts/commissions) by seller, category or product, with VAT handled correctly
* Review and approve a seller's products before they go live
* One payment from the shopper even when the basket spans sellers, split behind the scenes
* A [ledger](https://spreecommerce.org/docs/developer/core-concepts/sellers#payouts) of what every seller earned and what you've paid them
* [Stripe Connect](https://spreecommerce.org/docs/integrations/payments/stripe-connect) built-in: sellers onboard themselves, money splits automatically
* Sellers get their own back office — white-label it — and their own [API](https://spreecommerce.org/docs/api-reference/seller-api/introduction)
* Pay sellers through your own rails with a [payout provider](https://spreecommerce.org/docs/developer/providers/payouts)
* Seller Dashboard React application you can easily customize and make it on brand

### B2B & Wholesale

B2B buyers need different prices, rules, and paperwork than retail shoppers, and Spree 6.0 fully delivers on this front:

* Set up a customer's whole organisation — head office, divisions, branches — and who may buy for which part, with [Companies](https://spreecommerce.org/docs/developer/core-concepts/companies)
* Let a buyer invite their own colleagues instead of emailing you
* Show each customer their own prices, their own product selection, or both, with [Catalogs](https://spreecommerce.org/docs/developer/core-concepts/catalogs)
* Enforce minimum quantities and pack multiples — 48 minimum, in 24s, so 72 is fine, and 50 isn't
* Set a minimum value for the whole order
* Capture the buyer's purchase order number at [checkout](https://spreecommerce.org/docs/developer/core-concepts/carts#checkout-requirements)
* [Tax exemption certificates and VAT IDs](https://spreecommerce.org/docs/developer/core-concepts/taxes#tax-exempt-customers), validated automatically
* Sell by the pallet, not just the parcel - define your own cartons, pallets and containers, and get freight totals on every order

### AI-native end-to-end

Both developers and merchants can easily connect Spree to their AI agents:

* Develop with agents with our collection of [Agent Skills](https://spreecommerce.org/docs/developer/agentic/overview)
* Manage your store with [Admin MCP server](https://spreecommerce.org/docs/developer/mcp/overview) - connect Claude, ChatGPT, Cursor, and others with ease!

### Cross-Border & Tax Compliance

Cross-border selling breaks on tax and duties more often than on language.

* Plug in [Avalara](https://spreecommerce.org/docs/integrations/tax/avalara) or similar instead of maintaining [rates](https://spreecommerce.org/docs/developer/core-concepts/taxes) yourself
* Capture a business customer's VAT number and apply EU reverse charge correctly
* Charge customs duties and import fees as [their own line](https://spreecommerce.org/docs/developer/core-concepts/fees), shown at checkout
* Classify products with commodity codes and country of origin, so labels carry a proper declaration
* Record why something was taxed the way it was — for e-invoicing and audits
* [Markets](https://spreecommerce.org/docs/developer/core-concepts/markets) with their own currencies, languages and tax treatment
* Omnichannel: [channels](https://spreecommerce.org/docs/developer/core-concepts/channels) for web, app, retail POS or wholesale, each with its own rules

### Inventory & Warehouse Management

Most platforms tell you what you have. Few help you get more of it.

* Raise purchase orders to suppliers and keep a supplier list — see [Inventory](https://spreecommerce.org/docs/developer/core-concepts/inventory)
* Record what actually arrived, including damage and shortfalls
* See why every stock movement happened and which document caused it
* Reserve stock so two shoppers can't buy the last one
* Stock comes off the shelf when goods ship, not when the order is placed
* Restrict a sales channel to specific warehouses — your trade channel ships only from the trade warehouse
* Connect your [ERP](https://spreecommerce.org/docs/developer/providers/erp) and let it stay the authority on stock

### Shipping & Fulfillment

* Live carrier rates at checkout instead of flat-rate guesses. [EasyPost integration](https://spreecommerce.org/docs/integrations/shipping/easypost) out of the box.
* Buy postage in Spree, or upload a label you bought elsewhere — see [Fulfillments](https://spreecommerce.org/docs/developer/core-concepts/fulfillments#shipping-labels)
* Tracking updates flow back automatically
* [Click and collect](https://spreecommerce.org/docs/developer/core-concepts/fulfillments#pickup), with real pickup locations
* Charge by postcode — free local delivery, island surcharges, city-only express
* Say which warehouses ship which products, in [delivery setup](https://spreecommerce.org/docs/developer/core-concepts/delivery-setup)
* Offer or hide a delivery method by basket value, weight or contents — no code
* Connect a [warehouse or 3PL](https://spreecommerce.org/docs/developer/providers/fulfillment) and let them fulfil
* Define package types, freight options and cartons

### Payments & Checkout

* Modern checkout for [Stripe](https://spreecommerce.org/docs/integrations/payments/stripe), [Adyen](https://spreecommerce.org/docs/integrations/payments/adyen) and [PayPal](https://spreecommerce.org/docs/integrations/payments/paypal) — wallets, BNPL, bank transfers
* Charge now, on dispatch, or manually — see [Payments](https://spreecommerce.org/docs/developer/core-concepts/payments)
* Saved cards for returning customers
* Orders complete even if the customer closes the tab mid-payment
* Offline methods too: cheque, bank transfer, cash on delivery
* Fully PCI-Compliant

### Returns & Post-Purchase

* [Returns, exchanges and damage claims](https://spreecommerce.org/docs/developer/core-concepts/returns-exchanges-claims), each tracked properly
* Your own rules for what's returnable and for how long
* Refunds to the original payment, to [store credit](https://spreecommerce.org/docs/developer/core-concepts/store-credits-gift-cards), or split
* Buy return labels from the dashboard

### Product Information Management

* [Product types](https://spreecommerce.org/docs/developer/core-concepts/products#product-types), so a book and a sofa can ask for different information
* Collections that fill themselves from rules you set
* [Custom fields](https://spreecommerce.org/docs/developer/core-concepts/metafields) on anything, editable by merchants without a developer
* A [media library](https://spreecommerce.org/docs/developer/core-concepts/media), with video — or connect your [DAM](https://spreecommerce.org/docs/developer/providers/dam)
* Digital products with controlled download links
* Connect your [PIM](https://spreecommerce.org/docs/developer/providers/pim) and let it own product data
* Typo-tolerant [search and filtering](https://spreecommerce.org/docs/developer/core-concepts/search-filtering)

### Pricing & Promotions

* [Promotions](https://spreecommerce.org/docs/developer/core-concepts/promotions) with stackable rules and generated coupon codes
* [Fees and surcharges](https://spreecommerce.org/docs/developer/core-concepts/fees) as their own line, not hidden in the total

### Reporting & Analytics

* Reporting is now built-in - the dashboard ships with over 20+ reports, not only on sales but also on your store performance, inventory, and operations
* Your staff can now build reports from the dashboard and share them

### Data Privacy & Compliance

Run your EU business with peace of mind - [Data Privacy](https://spreecommerce.org/docs/developer/core-concepts/data-privacy) is now a core Spree feature:

* Answer a "send me my data" or "delete me" request without engineering time
* Deleting a customer anonymises them, so your books and tax records stay intact
* Consent records proving what a customer agreed to, and when
* Price history for the EU Omnibus rules
* Right-of-withdrawal windows per market
* [Staff roles and permissions](https://spreecommerce.org/docs/developer/core-concepts/staff-roles) you define yourself

### React Admin Dashboard

A new [Dashboard](https://spreecommerce.org/docs/developer/dashboard/overview) experience rebuilt from the ground up on a modern tech stack - Vite, TanStack, and React:

* Mobile-ready, super fast, with dark mode
* Add your own pages and screens without forking anything
* Customize existing pages by adding your own components
* Sign staff in with your existing [identity provider](https://spreecommerce.org/docs/developer/providers/sso)
* Full RBAC support with UI to manage roles and permissions

### Headless & Composable

* One REST API, with fully typed clients for [storefront](https://spreecommerce.org/docs/developer/sdk/quickstart), Admin, and Sellers API
* Start from the [Next.js storefront](https://spreecommerce.org/docs/developer/storefront/nextjs/quickstart) or build your own
* [Webhooks](https://spreecommerce.org/docs/developer/core-concepts/webhooks) and [events](https://spreecommerce.org/docs/developer/core-concepts/events) for everything that happens

### DevOps and Observability

* New official Docker image, simplified deployment and management
* Monitor it in production with [OpenTelemetry](https://spreecommerce.org/docs/developer/providers/observability) built-in

### Upgrading from 5.6

```bash
npx spree upgrade
```

The [upgrade guide](https://spreecommerce.org/docs/developer/upgrades/5.6-to-6.0) covers every change and ships migration tasks for the data.

**Full Changelog:** https://github.com/spree/spree/compare/v5.6.1...v6.0.0

## 5.6.1 (2026-07-28)

### Searchable and sortable Metafields

Metafields can now be used as filters and sorters in both Store API and Admin API. This allows for more customization and flexibility without touching Spree core code. It works with both Database provider and Meilisearch!

```curl
GET /api/v3/store/products?q[cf_custom_material_i_cont]=wool
GET /api/v3/admin/products?q[cf_custom_weight_gteq]=3.5
GET /api/v3/store/products?sort=-cf_custom_weight
```

[Full documentation](https://spreecommerce.org/docs/developer/core-concepts/metafields#search-sort-&-filter)

https://github.com/spree/spree/pull/14353 contributed by @ifizza

### Other changes

#### Core
* Auto-enable the storefront wholesale portal on sample-data scaffolds  by @damianlegawiec in https://github.com/spree/spree/pull/14354
* Require storefront-visible payment methods for setup task by @damianlegawiec in https://github.com/spree/spree/pull/14355
* Make storefront_access preference nullable to inherit store default by @damianlegawiec in https://github.com/spree/spree/pull/14360
* Fix backfill_product_tag_tenants rake task by @KacperMekarski in https://github.com/spree/spree/pull/14366
* Refactor `ImportRunner`  also added option to run imports inline by @damianlegawiec in https://github.com/spree/spree/pull/14367
* Add ability to skip publishing events in Import by @damianlegawiec in https://github.com/spree/spree/pull/14369

#### Store API
* Expose `product_id` and Product at Wishlist Item API by @damianlegawiec in https://github.com/spree/spree/pull/14361
* Fix store credit card scope by @laaichiu in https://github.com/spree/spree/pull/14362

#### Admin API
* Add storefront gating preferences to Channel API by @damianlegawiec in https://github.com/spree/spree/pull/14356
* `type` on imports and exports is now the API shorthand (`"products"`,… by @damianlegawiec in https://github.com/spree/spree/pull/14363

#### Admin
* Add addresses table to customer page in admin dashboard by @KacperMekarski in https://github.com/spree/spree/pull/14352
* Add ability to download import template/example CSV in admin UI by @damianlegawiec in https://github.com/spree/spree/pull/14364

### Upgrading

```bash
npx spree bundle update && npx spree migrate
```

**Full Changelog:** https://github.com/spree/spree/compare/v5.6.0...v5.6.1

## 5.6.0 (2026-07-23)

We're excited to announce **Spree Commerce 5.6**, a release built around B2B enablement, merchandising, dev-ops, and localization.

### B2B Gated Storefronts

You can now configure [Sales Channels](https://spreecommerce.org/docs/developer/core-concepts/channels) to require signup to access them or require login to see prices. You can also disable guest checkout, making it ideal for any wholesale and B2B operations. Combine that with [customer-specific pricing with Price Lists](https://spreecommerce.org/docs/developer/core-concepts/pricing#price-lists), and you've got a powerful B2B commerce platform.

Our [Next.js Storefront](https://github.com/spree/storefront) now includes a full wholesale portal app with customer-specific pricing and approval workflows (request an account flow). You can now run DTC and B2B from a single storefront out of the box.

Wholesale app also includes a quick order form. Everything is open source and available for you to customize every inch of the experience.

Learn more about the [Wholesale Portal app](https://spreecommerce.org/docs/developer/storefront/nextjs/wholesale) in our documentation.

### Localized Admin Panel

The admin dashboard interface is now fully localized in over 50 languages. You can set your store's preferred admin language (can be different from your store content locale), and each team member can set their own. We also support RTL (right-to-left) layouts!

### Pre-Orders support

Spree now natively supports pre-orders. You can set the expected ship date and do limited sales/drops. Pre-Order settings live on the Variant level.

### Simplified deployment options

We've dropped the Redis requirement and a dedicated worker instance (you can still add them though). We've also made the Docker image build 40% smaller than Spree 5.5. By default, for background jobs we use the same database you're using for storing data, making the infrastructure much simpler to set up and manage.

For high-volume retailers and marketplaces with a large number of vendors and products, we still recommend using a dedicated worker instance. Check our new [Deployment Guides](https://spreecommerce.org/docs/developer/deployment/quickstart) for details.

### New email designs

Transactional emails received a much-needed glow-up, both system emails sent by the backend (eg., staff invitations, export ready) as well as consumer transactional emails (order confirmation, shipment shipped). Also, emails are now fully localized!

### Upgrading from 5.5

```bash
npx spree upgrade
```

For details, see the [Spree 5.5 to 5.6 guide](https://spreecommerce.org/docs/developer/upgrades/5.5-to-5.6).

### New contributors

* @caspianlwoods made their first contribution in https://github.com/spree/spree/pull/14089
* @laaichiu made their first contribution in https://github.com/spree/spree/pull/14168

**Full Changelog:** https://github.com/spree/spree/compare/v5.5.0...v5.6.0
