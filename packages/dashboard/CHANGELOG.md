# @spree/dashboard

## 6.1.1

### Patch Changes

- [#15597](https://github.com/spree/spree/pull/15597) [`39218b0`](https://github.com/spree/spree/commit/39218b0109a4877d58ba407a3e99e3588eb12858) Thanks [@coneybeare](https://github.com/coneybeare)! - Fixed the password reset email linking outside the dashboard when it is served under a sub-path, such as `/dashboard/`. The forgot password screen now asks for a link that keeps the base path, so the email opens the reset page instead of a 404.

- [#15585](https://github.com/spree/spree/pull/15585) [`a4879b7`](https://github.com/spree/spree/commit/a4879b738616a954e56185d37fa08fb3eebd065a) - Promotions have a Product tags rule: pick tags with the tag picker and choose whether an order's products must carry any, all or none of them. A line item discount then applies only to the matching products. The rule is translated into every dashboard language.

- [#15611](https://github.com/spree/spree/pull/15611) [`1a51dcb`](https://github.com/spree/spree/commit/1a51dcbb2911c09ba37da8eb8d1dd68ac0d31f7d) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Removed the SKU field's "PRODUCT-RED-S" placeholder. It looked like a SKU already assigned to the variant, so an empty SKU read as a real one.

- [#15607](https://github.com/spree/spree/pull/15607) [`7da99be`](https://github.com/spree/spree/commit/7da99bebfe562dc1e900dc88f4588e5d62a0db39) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - An admin dashboard tab left open across a deploy reloads into the new build when it next opens a page whose code the deploy removed. Before, it showed "Failed to fetch dynamically imported module", and "Try again" could never succeed.

- [#15608](https://github.com/spree/spree/pull/15608) [`97b9a42`](https://github.com/spree/spree/commit/97b9a4283b8172b5a0790ab1ef651da0bad398a8) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The translations editor's Original column shows a rich-text description as formatted text, with its paragraphs, lists, bold and links, instead of plain text with blank lines between paragraphs. A description stored as bare text still shows as plain text, and the HTML is sanitized before it is shown.

- [#15615](https://github.com/spree/spree/pull/15615) [`d4787ea`](https://github.com/spree/spree/commit/d4787ea16f5f0bc0de6c0544ab36ab4243a30f83) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Merchants can enter what each variant costs them in the product page's variant panel and in Bulk edit, so the margin reports stop counting unpriced items as free.

## 6.1.0

### Minor Changes

- [#15454](https://github.com/spree/spree/pull/15454) [`11546af`](https://github.com/spree/spree/commit/11546af366017bc2f7f264eac1104ac0b78cf518) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Settings → Business entities has an **Avalara company code** field on each entity, shown once the store has connected Avalara. Sales in markets that use the entity are reported to Avalara under that company. Left blank, they are reported under the company code set on the Avalara integration, as before. A code already used by another business entity is refused. A market's **Tax engine** field lists setup issues the engine still calculates with apart, under **Check the setup of …**, such as a market taxed by Avalara whose business entity has no company code.

- [#15453](https://github.com/spree/spree/pull/15453) [`bdb63b6`](https://github.com/spree/spree/commit/bdb63b6613aa8f37ce14c7f7ea73b4e1caa08496) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Settings → Business entities: a business entity can hold several EU VAT numbers, one per country, for a company registered for VAT in more than one EU country. The form shows the country under each saved number and refuses the same number twice. Each generated invoice prints the number for the country its goods ship from.

- [#15566](https://github.com/spree/spree/pull/15566) [`c1483ab`](https://github.com/spree/spree/commit/c1483ab5916eee163ca63018c999b20923f35baf) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added **Orders → Carts**: carts shoppers started but have not checked out, newest first, with their ID, email, name, status (Active or Abandoned), when they were started and last changed, item count and total. A cart is abandoned once it has not changed for the store's abandoned-cart window, as the reports count it. Filter by status, and by contact: **With email** keeps the carts a merchant can follow up, including signed-in customers whose cart has no email of its own. Each cart opens on a read-only page laid out like a draft order's, with its cards: items, taxes, discounts, fees, summary, customer and addresses with marketing consent, discounts and credit, and special instructions. The list offers the draft orders list's filters too: customer, sales channel, market, total, PO number, currency, language, billing name, SKU, and seller, which finds carts holding that seller's items. Slots `cart.main` and `cart.sidebar` take plugin cards. **Export** downloads the carts as a CSV file. An order's summary no longer counts its promotions and added tax twice: **Adjustments** now shows only manual discounts and fees, so the rows add up to the total.

- [#15130](https://github.com/spree/spree/pull/15130) [`75425be`](https://github.com/spree/spree/commit/75425be683d9f68177c9622a8436124212de5aee) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Categories and collections get a Publishing card with per-channel scheduling; a category hidden by an unpublished parent says so, with a link to the parent. Collections also get a rule builder for the seven new rule types, hand-picked and excluded products, and a Collection promotion rule. In a collection, Remove is offered on hand-picked products and Exclude on the ones its rules matched, and the product list catches up on its own after a rule change.

- [#15419](https://github.com/spree/spree/pull/15419) [`a1f84e2`](https://github.com/spree/spree/commit/a1f84e2c18aa42ecba55ebf5962ba835a6650d94) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Custom fields can be translated. Settings → Custom Fields has **Manage translations** on each field, for its label and each choice of a choice field, and Products → Translations lists custom fields. The translation editor of a product, category, collection, option type or the store now lists the text custom fields shoppers see on it, each named by its label.

- [#15089](https://github.com/spree/spree/pull/15089) [`f9420a4`](https://github.com/spree/spree/commit/f9420a4cecb5d594f008ddb6948043f4bb52a49d) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Custom field definitions edit validation rules and offer the new `date`, `date_time` and `choice` types. Custom field cards render a date picker and a choice picker, mark required fields, and check values before saving, and the product list filters and sorts by the new types.

- [#15437](https://github.com/spree/spree/pull/15437) [`6c6aa56`](https://github.com/spree/spree/commit/6c6aa56e708560a585402a0d816068f1989df6e9) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Custom fields can be filled in on more records. The supplier page has a Custom fields card. An order's fulfillments, returns, exchanges and claims, and an option type's values, have a **Custom fields** entry in their menu once the store defines a field for them. Settings → Custom Fields no longer offers record types nothing could write: addresses, credit cards, newsletter subscribers, payments, payment sources, refunds and stock levels.

- [#15373](https://github.com/spree/spree/pull/15373) [`296fc17`](https://github.com/spree/spree/commit/296fc174d534ca5537781351c936f763791822f7) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The email template editor offers `order.custom_fields` and `order_group.custom_fields` among the variables of the order and order group confirmations. With `spree_emails` 6.1, the default order confirmation, cancellation, order group confirmation and new order notifications print the order's storefront-visible custom fields, such as a delivery date filled in at checkout. A store that customized one of these templates, or the shared order summary partial, keeps its own version and sees the editor's notice that Spree updated the default; compare and merge the change from there. The new `spree/shared/custom_fields` partial is editable like the other shared partials.

- [#15377](https://github.com/spree/spree/pull/15377) [`0f0425b`](https://github.com/spree/spree/commit/0f0425b21ff47eed3ff914ae36b8ea45eeed50db) Thanks [@mad-eel](https://github.com/mad-eel)! - An integration that records its calls now has a call log page: how many calls were recorded and what share failed, then every call with its operation, status, duration and time, searchable by operation and filterable to failed calls, each opening to its request and response. The integration's settings sheet shows the latest calls and links to the page.

- [#15080](https://github.com/spree/spree/pull/15080) [`bf5f3db`](https://github.com/spree/spree/commit/bf5f3dbc96321bea087a67acac05d119050a5f1b) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Adds Settings → Business entities, where a merchant records each company they sell as: its legal name, registration number, address, tax numbers and the number formats of its invoices, receipts and credit notes. Getting Started gains an "Add your company details" step that leads there, and an order's Invoices section says what is missing until the company is added. The market form gains a Business entity field, and Store settings gain "Issue invoices automatically", with a warning while the company details are incomplete. On an order's Documents card, Generate issues an invoice, a receipt or a credit note with its PDF. Uploading an invoice now asks only for the file, its type and its number, with the dates and totals under "More details".

- [#15374](https://github.com/spree/spree/pull/15374) [`f8a5b20`](https://github.com/spree/spree/commit/f8a5b2056dbf38e1936b5ac7c973cb780d32ecab) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Product types gain a second field list, "Customers fill in when buying", for line item custom fields shoppers fill in when they add a product of that type to the cart (an engraving, a gift note), each with its own order and Required box. The order page shows each line's fields under the line, and staff correct them from an edit sheet beside them.

- [#15460](https://github.com/spree/spree/pull/15460) [`e04e2ed`](https://github.com/spree/spree/commit/e04e2ed88bbbbf217998d8cb73a3c8549277aafd) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Adds invoices and order documents to the admin. An order page gains an Invoices section, to upload an invoice, receipt or credit note, download it, send it to the customer again and see the customer's invoice request, and a Documents section for other paperwork, each document private unless shown to the customer. Orders → Invoices lists every invoice in the store, with filters and an export. The orders list gains a "Missing invoice" filter, and a seller's page shows how many of their orders are missing one. A seller payout gains a Commission invoices card. Store settings gain an Invoices card: whether new invoices are emailed to customers, and how many days after paying a customer may ask for one.

- [#15444](https://github.com/spree/spree/pull/15444) [`82d17c4`](https://github.com/spree/spree/commit/82d17c44c6f3b59544d1e3b3430614660bb7c2aa) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - An order's payments are a list that shows what each one was paid with: the card brand's mark and last digits, a wallet, or another way to pay such as Klarna, PayPal or iDEAL. A refused payment shows the gateway's latest reason in the list. Opening a payment shows one sheet with its source, every refusal, the card checks, captures and refunds with their transaction IDs, metadata, and the capture and void actions; the separate details dialog and metadata sheet are gone. A captured payment can be refunded from its sheet without a return: the amount starts at what is left to refund, and the reason can be picked from the store's list or typed in, which adds it to that list. A customer's page lists their saved payment methods after their addresses: each card with its brand, last digits, wallet and expiry, marking the default and any expired card, and other saved ways to pay such as a PayPal account. Staff who can edit customers can remove a saved card or source from its menu, after confirming.

- [#15346](https://github.com/spree/spree/pull/15346) [`688319f`](https://github.com/spree/spree/commit/688319ff52ae084ae68b4a0e347c9efc502b4837) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - A placed order's page ends with a Timeline that replaces the Order changes card: when it was placed, paid, refunded, shipped, changed, returned or canceled, who did each step, and the details behind it, such as a card's brand and last digits, a tracking link or what a change did to the total. A change waiting to be applied sits on top as a warning with Apply change and Discard. A payment or refund names the card or method it used, which opens that payment. A customer's page has a Timeline too, with the orders they placed or canceled, store credit and gift cards issued, spent and returned, and an erasure. Staff can comment on either, posting with Cmd+Enter (Ctrl+Enter off a Mac); the author can edit a comment for five minutes and delete it at any time.

- [#15547](https://github.com/spree/spree/pull/15547) [`31e92c0`](https://github.com/spree/spree/commit/31e92c072a7aa68c1868daad195710a5cf864c11) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - A placed order's Timeline shows the emails sent to the customer about it: the order confirmation, the cancellation, the download links, the shipping and delivery updates, a return's refund and the invoice, each with a mail icon and the address it went to. A resent email says "resent" and names who resent it. The address is the order's current email.

- [#15559](https://github.com/spree/spree/pull/15559) [`37ba7fb`](https://github.com/spree/spree/commit/37ba7fb6604302cc22a79c4e0b111eb45988f523) Thanks [@mad-eel](https://github.com/mad-eel)! - A failed payment on an order now says why it failed in plain words, such as "Insufficient funds", instead of the payment provider's message. The payment's details give that reason with a sentence on what happened and what to do about it, then each message the provider gave under a header naming the provider, beside the provider's own code for it under "Code".

- [#15369](https://github.com/spree/spree/pull/15369) [`161d98f`](https://github.com/spree/spree/commit/161d98fecb0dcecc003a956c5a558f3d9d434875) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The product page gains a Markets card below Publishing, with a "Sold in" setting: sell a product in all markets, in all markets except chosen ones, or only in chosen ones.

- [#15091](https://github.com/spree/spree/pull/15091) [`7e69b75`](https://github.com/spree/spree/commit/7e69b75994bc5084419ee49bffc648dc5944451f) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Gift cards can be sold as products. The product pages show the gift card switch, locked once the product has been ordered, and the products list can be filtered to gift cards. The order page lists the gift cards a paid order issued. Store settings add how long a bought card stays valid.

- [#15347](https://github.com/spree/spree/pull/15347) [`3f8e323`](https://github.com/spree/spree/commit/3f8e323b13807e5152b4237d4b477816ddaa2a67) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Order and customer custom field definitions have a "Customers fill this in" switch, so shoppers can fill the field in at checkout or at registration and in their account. It needs the field to be visible on the storefront, and turns off when the field is hidden. On an order or a customer, the custom fields card marks these fields "From customer".

- [#15395](https://github.com/spree/spree/pull/15395) [`9798cf9`](https://github.com/spree/spree/commit/9798cf9027d3c83eb206b63d83a870fd18c44e70) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Settings → Taxes now promotes the tax services installed with Spree (Avalara AvaTax by default): one not connected yet is offered with a Connect button, and one connected but used by no market points at Markets. A market's tax engine field does the same under the list of what the chosen engine does not handle, offering to connect or switch to a service that handles all of it.

- [#15377](https://github.com/spree/spree/pull/15377) [`be8c68b`](https://github.com/spree/spree/commit/be8c68b704df706a1eccf9576706f2a56e6bc196) Thanks [@mad-eel](https://github.com/mad-eel)! - The market form now warns when the chosen tax engine finds a problem in the store's setup that stops it calculating, such as a location it ships from without an address, with the locations it names in bold.

- [#15494](https://github.com/spree/spree/pull/15494) [`be80f4c`](https://github.com/spree/spree/commit/be80f4cfbbd17a91c444469d67092fd071aca8c6) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The carrier picker on an order's fulfillments (**Add tracking**, **Fulfill** and **Upload label**) lists a carrier once for each country it runs a tracking site in, such as **InPost (Poland)** and **InPost (United Kingdom)**, or **DPD (Germany)** and **DPD (France)**. The tracking link opens that country's page. The parcel, the emails and the storefront keep showing the carrier's name without the country.

### Patch Changes

- [#15358](https://github.com/spree/spree/pull/15358) [`a7e1133`](https://github.com/spree/spree/commit/a7e11339b22855887b2cc49e5b8b7feee5fdddfe) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Products → Categories now loads every category instead of the first 100, so stores with more categories see each one under its parent, and dragging a category saves the right parent and position.

- [#15490](https://github.com/spree/spree/pull/15490) [`1112fac`](https://github.com/spree/spree/commit/1112fac8866f1bcef68923016db08311c4808d09) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Publishable keys in Settings → API keys now have a **Server-side key** setting, for a storefront that calls Spree from its own server. It is ticked by default when creating a key and can be switched on an existing key from its edit sheet, so a current storefront can move over without a new key. The help text says to turn it off for a key used in a browser or app. Server-side keys carry a badge in the list.

- [#15564](https://github.com/spree/spree/pull/15564) [`02b2fa4`](https://github.com/spree/spree/commit/02b2fa4b6619052f0894de4225485b19a16684c2) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - A customer's email address on the order page and on the customer page is now a link that opens the merchant's mail client, instead of text to copy. An erased customer's address is still shown as absent and is not linked.

- [#15551](https://github.com/spree/spree/pull/15551) [`03f1906`](https://github.com/spree/spree/commit/03f19063086659409790a123e65069d8bb84f137) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The prompt shown before settling a seller from the seller page now matches the store's payout provider. With the built-in provider it still says no money is sent and the payout must be marked paid. With a provider that pays sellers, such as Stripe Connect, it says the payout covers what the provider can pay out now, goes to the seller's bank, and completes once the provider confirms it. The provider comes with the seller's balances, so staff who settle payouts need no access to settings to see it, and saving a new provider in settings updates the prompt straight away. If the provider changes while the prompt is open, settling is refused and the prompt describes the new provider next time. A refused settlement now shows one error message instead of two.

- [#15464](https://github.com/spree/spree/pull/15464) [`21b3dbc`](https://github.com/spree/spree/commit/21b3dbc2d52f118fd0bdb5498b99e116c2625299) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The dashboard now needs `@tanstack/react-router` 1.171 or later. The router plugin it ships with requires it, and an app on 1.170 ended up with two copies of the router that fail to type check. Upgrade the router in your host app alongside this release.

- [#15428](https://github.com/spree/spree/pull/15428) [`d7ce0e7`](https://github.com/spree/spree/commit/d7ce0e786db0c8e2284256a2b9ccd96467c91724) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The dashboard holds still while it loads: the settings sidebar no longer slides shut on a cold load, and loading placeholders on the login page, the customer orders card and the store setup checklist match the size of what replaces them. Long product names on the products list wrap instead of pushing columns off the table, and people's initials skip suffixes such as "III". On phones the app respects the notch and colours the status bar to match the theme.

- [#15477](https://github.com/spree/spree/pull/15477) [`2fdb2ba`](https://github.com/spree/spree/commit/2fdb2baf84915eb82d61f537b61ff4ee143a304a) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Tax categories settings: the default tax category no longer offers Delete, a refused delete shows the server's reason instead of failing silently, and turning Default off on the default category shows why it was refused.

- [#15332](https://github.com/spree/spree/pull/15332) [`7ed3b9e`](https://github.com/spree/spree/commit/7ed3b9ee31eb91d2fb26b090a4436974c8fb5760) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - On the order page, Mark as delivered, and Mark arrived on a parcel's last tracked consignment, now ask whether to email the customer that the order was delivered. Settings → Emails → Templates lists the new Order delivered email.

- [#14823](https://github.com/spree/spree/pull/14823) [`39eab1a`](https://github.com/spree/spree/commit/39eab1a206eaf835917e19148490b46311f07949) Thanks [@mad-eel](https://github.com/mad-eel)! - A capture, void, refund or order completion that the payment gateway refuses now refreshes the order, so the failed payment shows without reloading the page. Capture and void from the order's payments list say why they were refused.

- [#15338](https://github.com/spree/spree/pull/15338) [`e835791`](https://github.com/spree/spree/commit/e8357916020c45a4a521e46e5ff898b2ba86309b) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The order page's **Receive items** dialog takes, per line, how many units are resellable and how many are not, and stays on the return's **Actions** menu until every unit has arrived. Each received line reads "2 of 3 received" and how many units are not resellable.

- [#15471](https://github.com/spree/spree/pull/15471) [`024c1fb`](https://github.com/spree/spree/commit/024c1fbe5ed30f3db3f7aa3f86fb4a7b273be2d6) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The payment sheet now explains its card checks in plain words instead of the gateway's raw code: what the security code result means, whether the street address and the postal code each matched, why a check was not run, and what to do before shipping when a check did not pass or could not be run. The raw code stays alongside, in small print, for taking it up with the provider.

- [#15440](https://github.com/spree/spree/pull/15440) [`d4f973f`](https://github.com/spree/spree/commit/d4f973fe234cb13dc02da304103941d260cdabd4) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - A seller payout's commission invoices now show as a table with number, type, issue date and total, like the transfers beside them.

- [#15508](https://github.com/spree/spree/pull/15508) [`9e3606b`](https://github.com/spree/spree/commit/9e3606b74131e0b29f921ac8f34c1d5eadfcc358) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The price list page now shows how many prices are configured as soon as products are added and saved, instead of only after a reload.

- [#15534](https://github.com/spree/spree/pull/15534) [`ba7a1e8`](https://github.com/spree/spree/commit/ba7a1e8bc28086439c806820317e550ac00a1b3c) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Edit prices no longer deletes a price when text such as `abc` is typed or pasted into a Price or Compare-at cell. The cell keeps its value and a message above the grid says the entry is not a price; clearing a cell still removes the price. A quantity break's quantity must be a whole number of 2 or more: text there used to be saved as the variant's own price. Saving a quantity break that has a price but no quantity is refused instead of replacing the variant's own price, and clearing a saved break's quantity removes the break.
  
  Leaving the trailing blank row of a ladder empty no longer adds an empty break that showed as an unsaved change and could never be saved.

- [#15417](https://github.com/spree/spree/pull/15417) [`2df5d12`](https://github.com/spree/spree/commit/2df5d121a60e17eba912052f6992a4a550f4cf83) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The dashboard now type checks against DOMPurify 3.5.1, which can return no content when it cannot parse release notes. New projects created with `create-spree-app` install that version and failed `tsc` without this.

- [#15467](https://github.com/spree/spree/pull/15467) [`249dbf8`](https://github.com/spree/spree/commit/249dbf891c783671356cfcf0155b6092a80eebe6) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Report tables scroll sideways inside their card when their columns do not fit, instead of squeezing the dates onto several lines and cutting off the last column. The pinned column labels stay over their own columns while the table scrolls.

- [#15464](https://github.com/spree/spree/pull/15464) [`21b3dbc`](https://github.com/spree/spree/commit/21b3dbc2d52f118fd0bdb5498b99e116c2625299) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - In the role editor, the Read only, Full access and Clear buttons now change only the permissions you hold yourself. Permissions you cannot grant stay as they were, so a staff manager can edit a role that carries them without the save being refused.

- [#15515](https://github.com/spree/spree/pull/15515) [`6c9e2e8`](https://github.com/spree/spree/commit/6c9e2e8d5996b7002e0128ac816cbd48b012dd82) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The product page clears the Variants card's "will be removed on save" list after a successful save or a Discard.

- [#15346](https://github.com/spree/spree/pull/15346) [`f0171a1`](https://github.com/spree/spree/commit/f0171a14934622de11a065b09efe35f8677d2d2e) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Links in notices, alerts and help text now look like links, in the link colour with an underline on hover, instead of underlined text in the surrounding colour.

- [#15552](https://github.com/spree/spree/pull/15552) [`b01d8dc`](https://github.com/spree/spree/commit/b01d8dc0dae1482729100e6b655f546edc8fd9be) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Brought the admin screens in line with the dashboard UI rules. Buttons styled as links (certificate and payout invoice downloads, the "Manage payment methods" action) are ghost buttons. Text links use the link style with a hover underline and focus ring. Card separators use the subtle border, and lists of rows inside cards (delivery methods, publishing channels, upgrade steps, seller onboarding requirements, tracking numbers, payment methods) are divided Item lists. Discarding an order change, disabling a webhook endpoint and deleting a category now ask first. Destructive confirms name the record they act on and say when a change takes effect immediately. Deactivating or unscheduling a price list no longer discards unsaved edits on the page, and switching between price lists or catalogs always loads the one opened. A webhook endpoint disabled by hand shows as Disabled, not Auto-disabled. Resending the order confirmation, resending download links and sending an invoice ask first and name the customer's email address.

- [#15463](https://github.com/spree/spree/pull/15463) [`ed21798`](https://github.com/spree/spree/commit/ed21798dd989e6fbc20a00b862e3a364a5aab272) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - An order's Add payment dialog now offers a payment method that needs a saved card only when the method can charge one with no buyer present. Methods that take payment only at checkout, such as PayPal, are left out. A saved-card payment that was never authorized, or was declined, offers Authorize and Capture in its menu and details; once authorized it offers Capture, and when its capture was refused, Retry capture.

## 6.0.7

### Patch Changes

- [#15302](https://github.com/spree/spree/pull/15302) [`da22aa0`](https://github.com/spree/spree/commit/da22aa0e06bff9e47128119cc920adf780c1b911) Thanks [@ifizza](https://github.com/ifizza)! - The order page's Add payment dialog asks the cards list for the chosen payment method, so another gateway's cards are not offered.

- [#15341](https://github.com/spree/spree/pull/15341) [`844f7fc`](https://github.com/spree/spree/commit/844f7fc4bd6bceee07013268d14a418cc68a0347) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The Create API key sheet lets an admin choose Full access (write_all) and Read all (read_all) again when the installation withholds some permissions from everyone, such as maintenance tasks turned off.

- [#15307](https://github.com/spree/spree/pull/15307) [`b5f703f`](https://github.com/spree/spree/commit/b5f703f8743e4452a4020af934f4efe4d139f1c0) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Changing the customer of an open order now asks for confirmation first. The dialog says the order moves to the new customer, and, when the previous customer's store credit or gift card is applied, that it is removed and returned to them, so the amount due goes back up.

- [#15245](https://github.com/spree/spree/pull/15245) [`26cf815`](https://github.com/spree/spree/commit/26cf8150d7ac4ad1753dc2f451303d108aa41b93) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The gift card row in an order's "Discounts & Credit" card no longer offers Apply or Remove once the order is placed, matching the discount code row. The API refuses both on a placed order.

- [#15323](https://github.com/spree/spree/pull/15323) [`6edb91d`](https://github.com/spree/spree/commit/6edb91d19aba80d846983e09452dd6527662763f) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - A report grouped by a dimension that has no value for some group no longer fails to render. Discounts by coupon code is the common case: promotions applied without a code form a group with no code, which now shows with an empty label.

- [#15239](https://github.com/spree/spree/pull/15239) [`275757a`](https://github.com/spree/spree/commit/275757add1e1954c6cabe2a9539fe82aa8a867fb) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Removing someone from staff, or clearing all their roles, now also refreshes the Staff page's pending invitations. The API revokes that person's other pending invitations for the store, so they leave the list together with the teammate.

- [#15313](https://github.com/spree/spree/pull/15313) [`9c0c36d`](https://github.com/spree/spree/commit/9c0c36d8efc3231aac36ea0df2c9f5fd8816bd51) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `StoreSetupFields` takes its `countries` as `Country[]` from `@spree/admin-sdk`, the type `auth.setupCountries()` now returns, in place of the removed `SetupCountry`. A host app that builds this list itself passes `Country` objects and reads the country code from `iso` instead of `code`.

## 6.0.6

### Patch Changes

- [#15236](https://github.com/spree/spree/pull/15236) [`321d9f0`](https://github.com/spree/spree/commit/321d9f0b0d00e71e0354a686b1dcf2a95d99bd54) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `@spree/dashboard` now ships its `CHANGELOG.md`, so what changed in the installed version can be read in `node_modules/@spree/dashboard/`.

- [#15195](https://github.com/spree/spree/pull/15195) [`2999886`](https://github.com/spree/spree/commit/2999886a21188c5e0e701ea57907d5179b26e12b) Thanks [@mad-eel](https://github.com/mad-eel)! - Add discount, Add fee, Add payment, Split fulfillment and a customer group's Add member report a failed save instead of staying open without a word. A stock location's on-hand row and a company's Add member dialog show a rejected value under its field.

- [#15265](https://github.com/spree/spree/pull/15265) [`d687295`](https://github.com/spree/spree/commit/d6872959314974a355fe6ad6e96ab929e69e838c) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - A payment's details dialog shows "Not available" instead of "Did not pass" when the address or security code check was not run — the issuer's system was unavailable, the card or its issuer does not support it, or the street line was not verified. The payments table's warning reads "Card checks not available" in that case. A result where the details did not match still shows "Did not pass" and "Failed card checks".

- [#15271](https://github.com/spree/spree/pull/15271) [`d6f8de8`](https://github.com/spree/spree/commit/d6f8de8207db74e72c0ea23d247f51745946a36a) Thanks [@mad-eel](https://github.com/mad-eel)! - A payment whose provider accepted a capture or void and has not answered yet shows as "Capture requested" or "Void requested", with no payment actions until the provider answers. A payment's details list its refunds with each one's status and, for a failed refund, the provider's reason.

- [#15195](https://github.com/spree/spree/pull/15195) [`2999886`](https://github.com/spree/spree/commit/2999886a21188c5e0e701ea57907d5179b26e12b) Thanks [@mad-eel](https://github.com/mad-eel)! - The purchase orders Columns picker offers Cancel by, Overdue and Past cancel-by, which could be filtered and sorted on but never shown.

- [#15195](https://github.com/spree/spree/pull/15195) [`2999886`](https://github.com/spree/spree/commit/2999886a21188c5e0e701ea57907d5179b26e12b) Thanks [@mad-eel](https://github.com/mad-eel)! - A purchase order unit cost typed with a comma ("3,80") is read as 3.80 in every browser. It was a number input, which Safari in English read as 380, saving the draft at 100 times the cost; it is now read in the admin's own format, like the store credit and price editors.

- [#15283](https://github.com/spree/spree/pull/15283) [`6f7cf35`](https://github.com/spree/spree/commit/6f7cf3571ca571cd2896580698794065ddd8c723) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The webhook endpoint form lists the new `store.updated` event under a Store group.

- [#15195](https://github.com/spree/spree/pull/15195) [`2999886`](https://github.com/spree/spree/commit/2999886a21188c5e0e701ea57907d5179b26e12b) Thanks [@mad-eel](https://github.com/mad-eel)! - Saving a supplier under a name already in use, or with an invalid email, shows the reason under the field on the supplier sheet and page instead of doing nothing.

- [#15195](https://github.com/spree/spree/pull/15195) [`2999886`](https://github.com/spree/spree/commit/2999886a21188c5e0e701ea57907d5179b26e12b) Thanks [@mad-eel](https://github.com/mad-eel)! - Create transfer from an Inventory row lets you choose where the stock leaves from. The line it adds no longer locks an empty From, which left Create draft disabled until the line was removed.
  From no longer offers the warehouse the transfer is going to, so choosing it cannot leave To showing an id instead of a name.

- [#14955](https://github.com/spree/spree/pull/14955) [`0e3f1b8`](https://github.com/spree/spree/commit/0e3f1b82817447b199f2df9bd57b5b813b7d3a69) Thanks [@mad-eel](https://github.com/mad-eel)! - Variant pickers wait for three characters before searching and say so, since a shorter variant search finds nothing. Searching for "1", "t" or "true" in a variant picker, or in the order and returns lists, no longer fails.

## 6.0.5

### Patch Changes

- [#15220](https://github.com/spree/spree/pull/15220) [`f32acce`](https://github.com/spree/spree/commit/f32accecc5873d951cbd5d57a8410aeffd33d7f8) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The admin dashboard renders the new `app.root` slot and hands the errors its error screens catch to plugins' `errorReporters`, which `@spree/dashboard-sentry` uses to report them to Sentry.

- [#15218](https://github.com/spree/spree/pull/15218) [`3336f17`](https://github.com/spree/spree/commit/3336f179583f8d17bcd8ae359e6a3d06ad273f91) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The products list's SKU column now shows each product's default variant SKU instead of "—" for every row. It requests the default variant only while the column is on.

- [#15230](https://github.com/spree/spree/pull/15230) [`53d2936`](https://github.com/spree/spree/commit/53d2936a5750d9a3b806b97a45c7712393b35622) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Resource tables now sort by clicking a sortable column header: the first click sorts ascending, the next flips the direction, and the header shows the current direction.

- [#15216](https://github.com/spree/spree/pull/15216) [`40fe3a3`](https://github.com/spree/spree/commit/40fe3a3640c3964ddcf78842f7af36f31be059b1) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Store settings gains a store logo upload, a meta keywords field in the search engine listing card and a Social media card for Facebook, X and Instagram.
- Updated dependencies []:
  - @spree/core@6.0.5

## 6.0.4

### Patch Changes

- [#15136](https://github.com/spree/spree/pull/15136) [`688ae75`](https://github.com/spree/spree/commit/688ae75c9bf25439928fadd2e914035cfc4803c2) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added supplier and customer group pages, picking products while creating a category, own and seller tabs on the stock locations list, and out of stock and low stock filters across all locations. One customer picker, with names, emails and Add new customer, is used everywhere a customer is chosen, and company members can be added from existing customers. The order page leads with its totals and next payment step and edits its customer in place; returns, exchanges and claims list their items like fulfillments. Currencies show their symbols, the markets table lists its regions, and Getting Started confirms each saved step.

- [#15136](https://github.com/spree/spree/pull/15136) [`688ae75`](https://github.com/spree/spree/commit/688ae75c9bf25439928fadd2e914035cfc4803c2) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Refreshed the look of the admin dashboard and the seller panel: the Inter font, one 13px text size, a neutral palette with 12px corners and a near-black dark theme. Fields, cards, switches, tabs and alerts share one style, list tables lose their frame and gain a compact row density, and date filters use a range calendar. Records on detail pages sit under titled sections instead of cards nested in cards, and the settings nav sits beside the icon rail.
  
  For plugin authors, `@spree/dashboard-ui` adds `Section`, `StatItem`, `ProductIdentity`, `CurrencyLabel`, `DateRangePanel` and new icons, and `@spree/dashboard-core` adds `useTableDensity`. The card `variant` prop is deprecated and has no effect: group records under a `Section` instead.

- [#15136](https://github.com/spree/spree/pull/15136) [`688ae75`](https://github.com/spree/spree/commit/688ae75c9bf25439928fadd2e914035cfc4803c2) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The media library opens as a large dialog with search, type and usage filters, upload, grid or list view and sorting, and the Media page gains the same views. Product media opens in a full-screen editor and can be removed in bulk, with files only deleted once the product saves, and each variant picks its images from the product's own.
  
  `MediaPickerSheet` is deprecated in favour of `MediaPickerDialog`, and `useFormDeleteProductMedia` in favour of marking files in `removed_media_ids` and saving with `useCommitRemovedProductMedia`. Both old names keep working until the next minor release.

- [#15136](https://github.com/spree/spree/pull/15136) [`688ae75`](https://github.com/spree/spree/commit/688ae75c9bf25439928fadd2e914035cfc4803c2) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Payment methods became a Payments page: payment providers with their logos and status, manual payment methods, a Checkout order sheet for the order checkout offers them in, and the payment capture setting. Bogus is marked as a test gateway. Tax by shipping address moved to the Taxes page, and a new Storefront & checkout page holds the storefront URL, storefront access, checkout and address settings that used to be on the store page. Settings pages show a label beside its control on desktop, and the store timezone is a searchable picker.
  
  `@spree/dashboard-core` adds `SettingsContainer`, `SettingsFieldGroup`, `SettingsRow`, `SettingsSelectField`, `SettingsSwitchField` and `TimezoneCombobox`, and `SettingsSection` takes an `icon`. The payment methods list table (`payment-methods`) is gone, so columns a plugin added to it no longer show.

- [#15176](https://github.com/spree/spree/pull/15176) [`8a1a876`](https://github.com/spree/spree/commit/8a1a8765c15209a60e4eb8bfc447fb90adfbebd9) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added Settings → System info, which shows the anonymised diagnostics report for bug reports, and Send feedback in the account menu, also offered when the server answers with an error. The report includes the dashboard's own `@spree/*` package versions. Detail pages offer View as JSON, with Copy JSON and Copy as curl.

- [#15181](https://github.com/spree/spree/pull/15181) [`9895bd8`](https://github.com/spree/spree/commit/9895bd8ce21f5201d52ed494cfa57d657b29bc50) Thanks [@dependabot](https://github.com/apps/dependabot)! - The dashboard packages accept i18next 27 and react-i18next 18 as peer dependencies, alongside i18next 26 and react-i18next 17.

- [#15183](https://github.com/spree/spree/pull/15183) [`4fff674`](https://github.com/spree/spree/commit/4fff67489e2df29c93edcdf1726426522db24ee3) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The `@tanstack/react-router` peer range starts at 1.170.46, the oldest version the dashboards type check against. Apps on 1.170.45 already failed to type check, so no working setup is excluded.

- [#15177](https://github.com/spree/spree/pull/15177) [`ab8f82f`](https://github.com/spree/spree/commit/ab8f82fc5d4f91beb42447f84df9106d79e7a39a) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The seller page shows the seller's last 30 days of net sales and commission, their orders with those still to fulfill, and their products, approving or sending back those in review in place. The onboarding checklist moves to the sidebar, and the products list can be filtered to products in review or sent back.

- [#15190](https://github.com/spree/spree/pull/15190) [`f9db63d`](https://github.com/spree/spree/commit/f9db63d5f25d75938bd813d14e5edf57580c470c) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The seller form schema, `ReadRow` and `ResourceImageField` move to `@spree/dashboard-core`, so the seller page shares them with the seller panel. Upload fields hide their drop zone once a file is attached and offer Replace beside Remove.

- [#15177](https://github.com/spree/spree/pull/15177) [`ab8f82f`](https://github.com/spree/spree/commit/ab8f82fc5d4f91beb42447f84df9106d79e7a39a) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Updating a seller takes `returns_address`, written inline like `billing_address`. It is saved onto the seller's returns stock location, or a new one for a seller who has none, so the seller page edits it in place instead of opening the stock location. `@spree/dashboard-core` exports `EditStockLocationSheet`, so a record page can open a location's editor without leaving the page.

- [#15170](https://github.com/spree/spree/pull/15170) [`09b1cde`](https://github.com/spree/spree/commit/09b1cdefb6742aa9e293369b6f77e02bb5e6499b) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added `sellers.invitations.create`, which invites someone to a seller's team without changing the seller's status. The seller page's team card uses it, so an approved seller can get its first user, and each pending invitation now has a Copy invitation link action.
- Updated dependencies []:
  - @spree/core@6.0.4

## 6.0.3

### Patch Changes

- [#15111](https://github.com/spree/spree/pull/15111) [`b037880`](https://github.com/spree/spree/commit/b037880301f991a7386f0f83a6c98753fc1b08c9) Thanks [@mad-eel](https://github.com/mad-eel)! - Added a Category mapper preview to the Sellers section. It shows where the Spree Enterprise page for mapping each seller's own categories to your marketplace's categories will appear once installed.

- [#15111](https://github.com/spree/spree/pull/15111) [`b037880`](https://github.com/spree/spree/commit/b037880301f991a7386f0f83a6c98753fc1b08c9) Thanks [@mad-eel](https://github.com/mad-eel)! - Saving a product no longer removes categories, collections or tags added after the page was opened, from another tab, a bulk action or an import. The product page now sends the product's categories, collections and tags only when you changed them.

- [#15087](https://github.com/spree/spree/pull/15087) [`5de3074`](https://github.com/spree/spree/commit/5de3074693359ad16623f9d522a6d5ab64d4b5f6) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Fixed "crypto.randomUUID is not a function" when the dashboard is opened over plain HTTP at an address other than `localhost`, for example a server's IP address. Saving anything failed, starting with the store setup page; it now works.
- Updated dependencies [[`5de3074`](https://github.com/spree/spree/commit/5de3074693359ad16623f9d522a6d5ab64d4b5f6)]:
  - @spree/core@6.0.3

## 6.0.2

### Patch Changes

- [#15029](https://github.com/spree/spree/pull/15029) [`4cfb2ab`](https://github.com/spree/spree/commit/4cfb2abfd613044e91a7e4b689f8294acb7dd700) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The command palette is now built on Base UI's Autocomplete instead of `cmdk`, so the dashboard no longer installs `cmdk` or any Radix packages. It looks and works the same: arrow keys move the highlight, Enter opens the highlighted row and Escape closes the palette. The `Command` components in `@spree/dashboard-ui` keep the props the dashboard uses: `shouldFilter` on `Command`, `value` and `onValueChange` on `CommandInput`, `value`, `keywords` and `onSelect` on `CommandItem`, and `heading` on `CommandGroup`. The `cmdk` options on `Command` for the highlighted row (`value`, `onValueChange`), custom matching (`filter`) and wrap-around (`loop`) are no longer available.

- [#15067](https://github.com/spree/spree/pull/15067) [`7152857`](https://github.com/spree/spree/commit/7152857e0c2d7c418cd95c4da59501c20b01b998) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Plugins can build their own order pages from the order page's building blocks, exported from `@spree/dashboard/orders`: `useOrderItemsEditor` (staged line editing with negotiated draft prices and a one-transaction save), `OrderEditItemsTable`, `AddLineItemDialog`, `OrderTotalsCard`, `useOrder`, the customer, logistics, purchase order, discounts and notes cards, and the new-order page's company and customer pickers. The order edit page now runs on the same hook.

- [#15057](https://github.com/spree/spree/pull/15057) [`ab0dec3`](https://github.com/spree/spree/commit/ab0dec332d93bf69deaa2ff794f5cfd7c2c75e79) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Admin API payments now return `can_void` and `can_capture`, which the payment method decides. The order page uses them to hide Void on captured payments that the gateway cannot void, such as Stripe. The dashboard no longer checks the payment status itself, so it needs a server that returns them.

- [#15032](https://github.com/spree/spree/pull/15032) [`5646a0b`](https://github.com/spree/spree/commit/5646a0be5e5b26ed5b1aaf8dc06eb5ba6a3e197e) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Release notes in the dashboard's notifications now use the HTML GitHub renders for each release, cleaned with DOMPurify, instead of parsing the markdown in the browser. They look the same as on GitHub, tables and code blocks included, and the dashboard installs about 100 fewer packages.

- [#15022](https://github.com/spree/spree/pull/15022) [`8890e33`](https://github.com/spree/spree/commit/8890e33bae96e6edc9e66d92b90feb012561a740) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Removed dependencies the packages no longer use, so installs are smaller. `@spree/dashboard` no longer lists `next-themes` or its own copies of the packages `@spree/dashboard-ui` already brings. `@spree/seller-dashboard` drops `@dnd-kit` and `lucide-react`, and `@spree/dashboard-ui` drops the unused TipTap bubble and floating menu extensions. Nothing changes for host apps or plugins.

- [#15040](https://github.com/spree/spree/pull/15040) [`7416961`](https://github.com/spree/spree/commit/7416961c06767a0ab558b0f244b41eaaef831c3b) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The staff settings page shows each member's status (active, locked or deactivated) and when they were last active. A new "View details" action opens a sheet with when they joined, who invited them and their signed-in sessions, each with its browser, IP address and last use. The admin SDK types gain `status`, `last_active_at`, the `inviter` and `sessions` expands, and the `Session` and `AdminUserStatus` types; `@spree/dashboard-ui` adds `BrowserIcon`.
- Updated dependencies [[`7416961`](https://github.com/spree/spree/commit/7416961c06767a0ab558b0f244b41eaaef831c3b)]:
  - @spree/core@6.0.2

## 6.0.1

### Patch Changes

- [#15015](https://github.com/spree/spree/pull/15015) [`29d95e3`](https://github.com/spree/spree/commit/29d95e388efb42568cf16ccadbe7a106195ece7e) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Fixed the invitation link redirecting anyone already signed in to the dashboard instead of letting them accept. Someone signed in as the invited account now accepts with one click, and someone signed in as another account is asked to sign out first. The seller panel's acceptance page shares these screens: an existing account confirms its password instead of being asked to set a new one, and the seller invitation lookup now says whether the invitee has an account.

- [#15008](https://github.com/spree/spree/pull/15008) [`c0b62dc`](https://github.com/spree/spree/commit/c0b62dc4ee13820b40b3c31627229eea1d9a52fd) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Custom fields stay open on product, category, collection and promotion pages, where they are edited as part of the page's form and saved with it. Pages that edit custom fields behind their own Edit button, such as orders and customers, still fold the card.

- [#15006](https://github.com/spree/spree/pull/15006) [`f227994`](https://github.com/spree/spree/commit/f227994feffde925ee3a0b21c2b2c661d91c08c4) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The admin dashboard now shows external references (the keys an ERP, PIM or CRM knows a record by) in the Metadata card, each with a copy button. They appear on product, order, category, company and seller pages, in the metadata sheet of returns and fulfillments, and in the stock location edit panel. The Admin API now returns external references for sellers too.

- [#15007](https://github.com/spree/spree/pull/15007) [`27bbcfa`](https://github.com/spree/spree/commit/27bbcfa8938e18bb54f10fd9685b784ed5587159) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - List filters in the admin dashboard are quicker to narrow. Dropdown menus show checkboxes instead of trailing checkmarks, and every multi-select row offers "Only" on hover to keep just that value, or "Select all" to widen back. Quick filters show the colours of the statuses they let through and a count when narrowed. The Add filter panel lists values as checkboxes under an "Any …" row that clears the field, statuses can be picked several at once, and clicking a filter chip reopens the panel on that field. The Add filter button is now an icon with a tooltip.

- [#15010](https://github.com/spree/spree/pull/15010) [`9f0550e`](https://github.com/spree/spree/commit/9f0550e81e0afe36148887814ac13bc94c09714d) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Store setup moved from a Getting Started nav entry to a checklist card above the account menu in the admin dashboard. It shows overall progress and every step, marks the next one to take, and each step goes straight to where it is done: a settings page, or the address and storefront dialogs opened in place. The card can be minimized to its header, and stays that way until expanded again. Like the old entry, it disappears once setup is done or for staff who cannot change the store. The Getting Started page and the seller panel's onboarding page use the same step icons, now exported from `@spree/dashboard-ui` as `StepIcon` and `StepProgressRing`. `AppShell` gains a `sidebarWidget` prop for cards pinned above the account menu.

- [#15004](https://github.com/spree/spree/pull/15004) [`6116abf`](https://github.com/spree/spree/commit/6116abf1ef311859ceada1f4d09face26cbf64d6) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The admin dashboard now shows metadata on every record that has it. Detail pages end their main column with Custom fields and Metadata, both folded to a header that counts what they hold, so the page leads with the record itself. Records listed inside another page (payments, fulfillments, returns, claims, exchanges, store credits, shipping labels, discounts, fees and seller requirement submissions) get a "View metadata" item in their row menu, and settings records edited in a side panel show it in a collapsed section; both appear only when the record has metadata.

- [#15001](https://github.com/spree/spree/pull/15001) [`21dc28f`](https://github.com/spree/spree/commit/21dc28f68623bcd141a349b597b8b872fd57b9dd) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Fixed Store Settings so the time zone picker always shows the store's saved zone, and choosing "Use the default language" clears the store's admin language instead of keeping the previous one.

- [#14997](https://github.com/spree/spree/pull/14997) [`730c9da`](https://github.com/spree/spree/commit/730c9daa414b19fd125c03aa095ae23ea2cc91ab) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added localized storefront SEO settings. Merchants edit the store's SEO title and meta description on Store Settings and translate them for each supported language. The Store SDK reads them with `client.store.get()`, and the Admin SDK reaches the store's translations with `client.store.translations.get()`.
- Updated dependencies [[`21dc28f`](https://github.com/spree/spree/commit/21dc28f68623bcd141a349b597b8b872fd57b9dd)]:
  - @spree/core@6.0.1

## 6.0.0

### Minor Changes

- [#14982](https://github.com/spree/spree/pull/14982) [`348c5bb`](https://github.com/spree/spree/commit/348c5bbeb94eb73dacbe3dbe10b8951eb469c553) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added Settings → Maintenance tasks. The Upgrade tab lists the data steps a Spree upgrade needs, in order, and runs them one at a time; a store with nothing to convert is told it is up to date. The History tab records every run, from the dashboard or the command line, and each run opens a sheet with its progress, results and a Cancel button. The page is hidden when `SPREE_MAINTENANCE_TASKS_DASHBOARD_ENABLED=false`.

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

- [#14952](https://github.com/spree/spree/pull/14952) [`caaaee2`](https://github.com/spree/spree/commit/caaaee2915) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - A store credit's `created_by` is now an `Actor` rather than an `AdminUser`, since a credit issued with a secret API key records the key as its issuer. The dashboard hides refunding a return, resolving a claim, fulfilling an exchange and refunding on cancel from roles without the refunds permission.

- [#14970](https://github.com/spree/spree/pull/14970) [`fb8a9ce`](https://github.com/spree/spree/commit/fb8a9ce01e) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - A webhook endpoint's subscriptions must now be `*`, an event name, or a name with `*` in place of whole segments (`order.*`, `*.created`), with at most 200 entries of up to 100 characters each; the API's 422 names the rejected entries. `@spree/core` exports the rule as `WEBHOOK_EVENT_PATTERN`, `isWebhookEventPattern`, `WEBHOOK_SUBSCRIPTION_MAX_LENGTH` and `WEBHOOK_SUBSCRIPTIONS_MAX`, and the dashboard's webhook form checks it before saving, refusing an invalid custom event inline. `FieldError` no longer crashes on the sparse per-item error array react-hook-form produces.
- Updated dependencies []:
  - @spree/core@0.3.0

## 1.0.0-rc.5

### Minor Changes

- [#14911](https://github.com/spree/spree/pull/14911) [`3ca1f5e`](https://github.com/spree/spree/commit/3ca1f5e32f2e3cbb249d27571388e488153afd12) Thanks [@KacperMekarski](https://github.com/KacperMekarski)! - Company members can now pick their company's addresses when choosing where an order goes. Picking a company site at checkout used to be dropped without an error, because the cart only ever looked in the buyer's own address book. A new `GET /store/carts/:id/addresses` returns everything a cart may be shipped or billed to — the buyer's book plus the sites of the company set as the cart's `company_id` and the ones it inherits, limited to the countries the cart's market sells to — and `client.carts.addresses.list()` reaches it. The company has to be set on the cart explicitly: a buyer who belongs to a single company is not assumed to be buying for it when it comes to addresses. Every `Address` now carries the `owner` it is filed under (`null` for an address in no book, such as the copy a placed order keeps), so a picker can label the two books from one response. On the Admin API this `owner` object replaces the separate `owner_id` and `owner_type` fields. Unlike the other cart endpoints this one needs a signed-in customer: it answers with the account's address books rather than the cart's own contents. Staff get the same reach: a company's sites are selectable when creating an order, and "use default addresses" takes the company's defaults for a company order. On a division's page, addresses inherited from the companies above it are labelled with their owner and cannot be edited there.

- [#14939](https://github.com/spree/spree/pull/14939) [`9c73a79`](https://github.com/spree/spree/commit/9c73a7908dbe35ecb0b3ce654f1b3d6705e9a0c3) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added custom field editing to variants, option types, sellers, promotions, gift cards, store credits, stock transfers, purchase orders, companies, payment methods, delivery methods, tax rates, product types, media and store settings. Sheets show the custom fields card only once the store defines a field for that type. On the product page, variant and media custom fields save with the sheet's Done, and widgets in their `product.variant.form_fields` and `product.media.form_fields` slots can save on Done through `onSave`. `FormActions` and `useFormSubmitShortcut` accept `dirty` for unsaved changes held outside the form. `client.customFields(ownerType, ownerId)` accepts each of these types.

- [#14940](https://github.com/spree/spree/pull/14940) [`44b1933`](https://github.com/spree/spree/commit/44b1933854a83f505b0b901b1fd57b1aa9ac167d) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added main-column slots to the order, customer, category, collection, purchase order and stock transfer pages (`<resource>.form_main`), and `delivery_profile.form_main` and `delivery_profile.form_sidebar` to the delivery profile page. The category and collection slots also render on the new category and new collection pages, and receive `mode`.

- [#14937](https://github.com/spree/spree/pull/14937) [`90f8f59`](https://github.com/spree/spree/commit/90f8f59209dbf287520236ca6b9eab510df9f3b9) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - New draft orders take a market, sales channel, currency and locale, chosen before any item is added. A market fixes the currency and the locales on offer. The item search on a new or existing draft order lists only what the buyer can be sold on that channel, priced as they would pay in that market; `variants.list()` accepts `order_id`, or `market_id`, `channel_id`, `customer_id`, `company_id` and `currency` for an order not yet created. `order_id` cannot be combined with the other fields, and `currency` on its own also narrows the list. Order creation refuses items the buyer cannot order on the channel, and picks a market selling the requested currency when none is named. Changing any of these after items are picked asks before removing them.

- [#14935](https://github.com/spree/spree/pull/14935) [`ab4f2b0`](https://github.com/spree/spree/commit/ab4f2b055e7572d2f1d717a2e71e7630b16bd4f4) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added previews of Spree Enterprise features where they appear once installed: Quotes under Orders, Onboarding under Companies, Shopify under Sellers, Lots under Inventory, and Audit log in Users & permissions settings. Companies is now its own section in the sidebar rather than sitting under Customers. Set `VITE_SPREE_ENTERPRISE_PREVIEWS=false` at build time to leave the previews out. Settings entries accept a `badge`, and plugin pages under `/settings` get the settings page padding. Registry routes can sit under a built-in section (`/sellers/shopify`) instead of being taken by its record page.

- [#14940](https://github.com/spree/spree/pull/14940) [`44b1933`](https://github.com/spree/spree/commit/44b1933854a83f505b0b901b1fd57b1aa9ac167d) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added media library slots for plugins: `media.form_fields` in a file's detail sheet, saved with its Save button, and `media.context_menu` in the grid's right-click menu. Enter in any field of the sheet now saves it.

- [#14932](https://github.com/spree/spree/pull/14932) [`af9df9f`](https://github.com/spree/spree/commit/af9df9fc1d423ca88db7761ec9467fedfda76cd1) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The orders and draft orders lists can be filtered by market and locale, and show both as optional columns. Table definitions gain a `locale` filter type that lists the store's languages by name.

- [#14940](https://github.com/spree/spree/pull/14940) [`44b1933`](https://github.com/spree/spree/commit/44b1933854a83f505b0b901b1fd57b1aa9ac167d) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added product page slots for plugins: `product.form_main` at the end of the main column, `product.media.form_fields` in the media editor, `product.media.actions` in the Media card, and `product.variant.form_fields` in the variant editor, with `seller.product.*` counterparts in the seller panel. `product.form_sidebar` now also renders on the new product page, and both column slots receive `mode`. Fields on a media or variant row register under the `product.media` and `product.variant` form keys and save with the product.

- [#14940](https://github.com/spree/spree/pull/14940) [`44b1933`](https://github.com/spree/spree/commit/44b1933854a83f505b0b901b1fd57b1aa9ac167d) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added `<resource>.form_fields` slots to the create and edit sheets for markets, stock locations, tax rates, tax categories, sales channels, policies, package types, product types, delivery zones, delivery methods, option types and customer groups. Fields a widget binds there save with the sheet. The seller panel's stock location and package type sheets use `seller.stock_location.form_fields` and `seller.package_type.form_fields`. `HostFormSlot` renders a slot that exposes a form which isn't wrapped in `FormProvider`.

### Patch Changes

- [#14934](https://github.com/spree/spree/pull/14934) [`dc2f1a7`](https://github.com/spree/spree/commit/dc2f1a786e4a11d6e36475ff9f7c5296ab817b14) Thanks [@mad-eel](https://github.com/mad-eel)! - A customer's own data request now waits for confirmation from the account's email address. `client.customer.dataRequests` lists, reads and opens requests, and `create` takes a `redirect_url` for the page the emailed link opens. `client.dataRequests.confirm(token)` confirms one from that page, and `client.dataRequests.get(token)` reads it, with the download link once the export is ready. `DataRequestStatus` gains `awaiting_confirmation` and `lapsed`. The dashboard's email editor lists the new confirmation email.

- [#14944](https://github.com/spree/spree/pull/14944) [`a0e5b66`](https://github.com/spree/spree/commit/a0e5b66419569d1e91d3b1eaf180444b73c65cd1) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added every status, kind and other value list the Spree API returns to `@spree/core`, each as a list of its values (`PRODUCT_STATUSES`, `MEDIA_TYPES`, …) and a type (`ProductStatus`, `MediaType`, …) — open where extensions may add values, closed otherwise — plus `subsetOf` for picking the values an action accepts with each one checked at compile time. The SDKs re-export these types instead of each carrying its own copy, so their names and values are unchanged. The dashboards and the seller panel build their status filters and action checks from these lists, so a status added on the server shows up without a dashboard change. Value lists the SDKs used to spell out inline, such as a seller transfer's `kind`, now have names of their own; `MediaType`, `CollectionRuleMatchPolicy` and `CollectionSortOrder` in `@spree/admin-sdk`, and `ClaimResolution` in `@spree/dashboard-ui`, now come from the generated lists under the same names. A seller's `tax_remittance` and `payouts_schedule_interval`, a claim's `resolution`, a collection's `sort_order`, a shipping label's `format`, purchase order and stock transfer statuses, and tax and commission lines' `taxability_reason` are now typed with their lists instead of as plain strings.

- [#14936](https://github.com/spree/spree/pull/14936) [`06fc8b0`](https://github.com/spree/spree/commit/06fc8b06574742b63f15e355ea352f67655459c1) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Weight and dimension units are closed code lists, exported as `WeightUnit` and `DimensionUnit` (values and types) like `CountryCode` and `CurrencyCode`, and every unit field in responses and request types uses them; unit fields in requests accept `null` to fall back to the store default. The Admin and Seller SDKs publish one `VariantParams` type: `ProductVariantParams`, `VariantCreateParams` and `VariantUpdateParams` build on it. The Seller SDK's `SellerProductVariantParams` is renamed to `ProductVariantParams` (the old name stays as a deprecated alias). The variant editor and bulk variant editor now offer feet as a dimension unit.
- Updated dependencies [[`a0e5b66`](https://github.com/spree/spree/commit/a0e5b66419569d1e91d3b1eaf180444b73c65cd1)]:
  - @spree/core@0.2.0

## 1.0.0-rc.4

### Minor Changes

- [#14916](https://github.com/spree/spree/pull/14916) [`a7aa0e5`](https://github.com/spree/spree/commit/a7aa0e51f1e7eb7847efcef27b12e53913a5defd) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Admin API payments now include `avs_risky` and `cvv_risky`, and can expand `capture_events`, each capture of the money the payment authorized. On the order page, a payment whose card failed the issuer's checks is flagged, and each payment's menu opens a details dialog with the address and security code check results and the list of captures.

- [#14913](https://github.com/spree/spree/pull/14913) [`9688d11`](https://github.com/spree/spree/commit/9688d11a6033d310557080da9ff5208433eee495) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Admin API payments now include `gateway_dashboard_payment_url`, a link to the payment in the payment provider's own dashboard. On the order page, each payment's menu shows a "View at {payment method}" link when the provider offers one, so staff can look up the full payment details there.

- [#14922](https://github.com/spree/spree/pull/14922) [`214c5aa`](https://github.com/spree/spree/commit/214c5aa64bb78fe1ff88696c4f62fe94187c1622) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added `taxExemptionReasons`, the store's own list of reasons a business can give for buying without tax, with list, get, create, update and delete. Each reason has a `code` the tax engine receives. Tax exemption certificates now point at a reason with `tax_exemption_reason_id` instead of recording `reason_code`, and can expand `tax_exemption_reason`. `taxProviders.list()` is now typed (`TaxProviderOption`) and says which exemption reason codes each engine reads. The dashboard gains one Settings → Taxes page with tabs for tax categories, tax rates and exemption reasons, which also shows the tax service each market uses; the certificate form offers the store's reasons.

### Patch Changes

- [#14917](https://github.com/spree/spree/pull/14917) [`dd72579`](https://github.com/spree/spree/commit/dd72579df100ac42e46137851941f292c378172e) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Apps no longer choose the versions of `@tanstack/react-table`, `@tanstack/react-hotkeys` and `@hookform/resolvers` used inside the dashboard packages: they are now regular dependencies, so upgrading them in an app (for example to React Table 9) no longer breaks type checking or the dashboard itself. Table column definitions are available as `DataGridColumn` from `@spree/dashboard-ui`. The TipTap menu extensions are pinned to the same version as the rest of the editor.
  
  `@spree/dashboard` and `@spree/seller-dashboard` now list the libraries they share with the app (React, TanStack Router and Query, React Hook Form, i18next, react-i18next and the Spree dashboard packages) as peer dependencies, so the app's copy is the only one. Before, an app on a different version got a second copy, which crashes React or makes plugins disappear. Apps must list these packages as their own dependencies; the starter templates now include React Hook Form, i18next and react-i18next.

- [#14900](https://github.com/spree/spree/pull/14900) [`11b9a03`](https://github.com/spree/spree/commit/11b9a03c775fce616a9cd73cb39fa47e7b88bb13) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Currency pickers that offer every currency now show the same list on every browser: the currencies Spree accepts that are still in use.

- [#14833](https://github.com/spree/spree/pull/14833) [`b38df6e`](https://github.com/spree/spree/commit/b38df6ef3efce15705cb23c2774eb301021861d5) Thanks [@mad-eel](https://github.com/mad-eel)! - The market form's tax switch is now "Prices include tax" and decides whether customers pay the price as entered with tax inside it or have tax added at checkout. The tax rate form and list no longer show "Included in price".

- [#14905](https://github.com/spree/spree/pull/14905) [`e7d276d`](https://github.com/spree/spree/commit/e7d276dbc5c36c03466cefd0d40d439135d4c464) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The email branding preview now shows a newly uploaded or removed logo before saving, and refreshes after saving. The logo now sits in the Branding section of email settings. `EmailTemplatePreviewParams` accepts `mailer_logo_signed_id`.

- [#14914](https://github.com/spree/spree/pull/14914) [`1ff3b91`](https://github.com/spree/spree/commit/1ff3b911308ccc248c946b1c27f2fe5e435b7c57) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `unit_cost` is now required on every purchase order item (`PurchaseOrderItemParams`), matching what the API already enforced. The dashboard's purchase order form now starts each line with an empty cost, so Save stays disabled until the merchant prices every line, instead of filling in zero.

## 1.0.0-rc.3

### Minor Changes

- [#14856](https://github.com/spree/spree/pull/14856) [`05d6372`](https://github.com/spree/spree/commit/05d637294259a03b53e1849be6638bcb2b328d14) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The Admin and Seller APIs no longer return `display_*` money fields, so their types drop them; format the amount with its currency instead. The dashboard and seller panel format every amount in the admin's own language. `formatMoney` writes a currency's ISO 4217 decimals and takes `{ unitPrice: true }` for up to four.

- [#14859](https://github.com/spree/spree/pull/14859) [`9728851`](https://github.com/spree/spree/commit/9728851b963a288e89f00ab85bcb993d3ebf5293) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Plugins and host apps can now add pages outside a store, such as onboarding, sign-up and account pages. File routes go in the new `authenticatedRoutes` (signed-in users) or `publicRoutes` (anyone) directories of a plugin's `spree.dashboard` marker; registry routes take `scope: 'authenticated'` or `scope: 'public'` with a full URL path. Both mount at the root, outside the store layout, and a page that takes the path of a built-in page fails with an error naming it.

  The signed-in landing page at `/` can be replaced through the new `store_selection` slot, for example with a list of stores and a way to create one, and the login page renders extra content, such as a sign-up link, from the new `login.after` slot.

- [#14866](https://github.com/spree/spree/pull/14866) [`cbde8fe`](https://github.com/spree/spree/commit/cbde8fef8d27b91ef0cc415f3a7f69135b52113a) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `directUploads.create()` is replaced by `files.create()` and `files.upload()`, which uploads a file and resolves to a `signed_id` in one call, either straight to storage or in the request itself. The `signed_id` expires after a day. Every parameter that takes one is now named `signed_id` or `<slot>_signed_id` (`avatar_signed_id`, `logo_signed_id`, `attachment_signed_id`, `document_signed_id`, `file_signed_id`, `po_document_signed_id`, …). In `@spree/dashboard-core`, `useDirectUpload` becomes `useFileUpload({ visibility })`, and `signedIdParam` builds the three-state write for an image or document field.

- [#14853](https://github.com/spree/spree/pull/14853) [`3001ebf`](https://github.com/spree/spree/commit/3001ebf19fa8c361f13a7d627384d4d86a829787) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Changed preferences to a typed contract. Every `/…/types` entry returns `schema`, the JSON Schema of the type's `preferences`, instead of `preference_schema`, and rows no longer repeat it; `PreferenceField` and `DeliveryPreferenceField` are replaced by `PreferenceSchema`. Each configurable family's settings are typed per `type` (`PromotionRulePreferencesMap`, `TypedPromotionRule`, …), and an extension adds its own by declaration merging. Store, channel, import and seller profile settings drop the `preferred_` prefix (`guest_checkout`, `timezone`, `delimiter`), the store's decimal settings are strings, and delivery methods read and write `calculator: { type, preferences }`. Preference writes are validated, refused with `invalid_preferences` and a JSON pointer per failing value. `paymentMethods.types()` lists every provider with `installed` set on those the store already has.

### Patch Changes

- [#14864](https://github.com/spree/spree/pull/14864) [`614347a`](https://github.com/spree/spree/commit/614347a959b753efa76ed3eff145840856dc009a) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The email template editor inserts an amount through the `money` filter (`{{ order.total | money }}`) instead of a pre-formatted `display_*` field. Email types gain the raw amounts the default templates now format: `total_minus_store_credits`, a line item's and a parcel item's `amount`, a parcel item's `price`, a fulfillment group's `cost` and `unpriced`, and a return's `refunded_total`.

- [#14884](https://github.com/spree/spree/pull/14884) [`9736316`](https://github.com/spree/spree/commit/9736316f970de9a8a360a5c88c9d91ef9783727a) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Removed the `display_*` money fields from the `Email*` types and Zod schemas; templates format amounts with the `money` filter. Added `EmailCustomer`, `EmailCustomerGroup` and `EmailNewsletterSubscriber`, which the password reset email's `customer` variable now uses.

- [#14885](https://github.com/spree/spree/pull/14885) [`34b80f0`](https://github.com/spree/spree/commit/34b80f0db561300db3e6982543c7ec724e2f4c03) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added `formatMoney(amount, currency, locale?, { unitPrice? })`, which formats a decimal-string amount in its currency and the reader's language with the currency's own decimal places, without passing it through a JavaScript number. The dashboard now uses the SDK's copy.

- [#14887](https://github.com/spree/spree/pull/14887) [`9b5911d`](https://github.com/spree/spree/commit/9b5911d12649671ce9896f28473a2940f9a1cba0) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Country and currency names move to the client: the Store API's country `name` and currency `name` and `symbol` are deprecated (name them with `Intl.DisplayNames`, format amounts with `formatMoney`), and the Admin and Seller APIs no longer return a country's `name`. The seller SDK's `SellerCountry` is now the generated `Country` type, and the setup country list's `locales` are typed as `LocaleCode[]`. The dashboard and seller panel name and sort countries in the admin's own language.

  In `@spree/dashboard-core`, `CountryOption` no longer has `name` and `countryFilter` is removed: name countries with `useCountryDisplayName` and sort them with the new `useSortByCountryName`, which collates in the admin's language.

- [#14886](https://github.com/spree/spree/pull/14886) [`6034c11`](https://github.com/spree/spree/commit/6034c11340ddc997e0287935992cc603be3d756e) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added the `LocaleCode` type: the locale codes Spree accepts (every ISO 639-1 language plus regional variants such as `en-US` and `pt-BR`). Order, cart and market locales, the store's default, supported and available locales, and the matching request params now use it. The dashboard validates locale fields with the new `localeCodeSchema`.

  The Store API's locale `name` is deprecated (name a locale from its `code` with `Intl.DisplayNames`) and the Admin API no longer returns it, so the admin SDK's `Locale` type drops `name` and types `code` as `LocaleCode`; the dashboard names locales in the browser.

- [#14852](https://github.com/spree/spree/pull/14852) [`3525c00`](https://github.com/spree/spree/commit/3525c00440076a17cce671f3e20801309d8ba586) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Money fields are now shown and read in the number format of the person using the dashboard, whatever the currency or market: an admin whose dashboard is in German types `1.234,56` for dollars and euros alike. Previously the format followed the currency's market, which was ambiguous when two markets shared a currency. `useFormCurrencyLocale` and the panel client's `markets` entry are removed; use `useMoneyLocale()`.

- [#14856](https://github.com/spree/spree/pull/14856) [`f508a38`](https://github.com/spree/spree/commit/f508a389f7f09f5ca85bfa32a2dfcec9517ea1bf) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Preferences of the new `money` type are shown with their currency's symbol in settings forms and as money in calculator summaries, instead of being guessed from the preference's name. `PreferenceField.type` documents the `money` type.

- [#14869](https://github.com/spree/spree/pull/14869) [`bf1f47d`](https://github.com/spree/spree/commit/bf1f47daaca69e9262e63bced762c350206395a5) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Purchase order documents on orders can now be Excel, OpenDocument or CSV spreadsheets, as well as PDFs, images and Word documents.

- [#14879](https://github.com/spree/spree/pull/14879) [`f184f25`](https://github.com/spree/spree/commit/f184f25097c94977eb930ac34dcbac98ff8ced7d) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Methods that delete a record are named `delete` in both SDKs. In the Seller SDK, `taxIdentifiers.remove`, `team.remove` and `invitations.revoke` are now `taxIdentifiers.delete`, `team.delete` and `invitations.delete`. In the Admin SDK, `sellers.team.remove` and `sellers.invitations.remove` are now `sellers.team.delete` and `sellers.invitations.delete`. Methods that detach something from a cart or order (`remove`), or change a record without deleting it (`revoke`), keep their names.

  Seller SDK types are corrected: `team.invite` returns the `Invitation`, and `auth.providers` returns `AuthProvidersResponse`.

- [#14858](https://github.com/spree/spree/pull/14858) [`a90a9cc`](https://github.com/spree/spree/commit/a90a9ccc68caff9349af1c0a888e6497f72d7228) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Every filterable list method now takes typed filter and sort parameters, including returns, claims, exchanges, custom fields, digital links, payouts, imports and the rest that still accepted any key. The building block for custom field value filters is now `CustomFieldValueFilters`, so it no longer hides the generated filters for custom field lists. The product digital files list now pages by 25 as intended.

- [#14854](https://github.com/spree/spree/pull/14854) [`90af080`](https://github.com/spree/spree/commit/90af080e5e3745423475ef9deef21f4dfc0bb71b) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - List methods of documented endpoints now accept typed filter and sort parameters, generated from the filters each endpoint actually accepts; methods of endpoints the API reference does not document yet keep loose parameters. A misspelled filter, a filter the endpoint does not support, or an unknown sort field is now a type error instead of a request that silently returns the unfiltered list. `ProductListParams`, `CategoryListParams`, `CollectionListParams` and `OrderListParams` keep their names and are now generated; they no longer accept arbitrary keys. Filters an app adds through its own extensions can be sent unchecked inside `q` (`list({ q: { erp_id_eq: 'ERP-1' } })`), generated as declarations with `spree filters types`, or declared by hand by extending `<Resource>FilterExtensions` and `<Resource>SortExtensions`. The filter building blocks (`TextFilters`, `SortKey`, …) are exported for those declarations.

  The dashboard's allowed-origins search, delivery zones by profile, and several filters and sorts on payment methods, sellers, option types, markets, custom field definitions and gift cards now take effect; the API used to ignore them.

- [#14876](https://github.com/spree/spree/pull/14876) [`5c1eeee`](https://github.com/spree/spree/commit/5c1eeee6b5f2570c34271bcd8fd6c93fa6dbe36e) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Request types that served both create and update are split by action, so creating marks what the API requires (a company's or tax rate's name, a tax registration's kind and value, an address's name, street, city and country) while updating takes any field. `AddressParams` and `CompanyAddressParams` in `@spree/sdk` stay as deprecated aliases until 6.1. The Admin SDK's `orders.payments.capture(orderId, id, params?, options?)` takes an optional `{ amount }` for a partial capture; request options move from the third argument to the fourth.

  A tax exemption certificate's `issued_at`, `expires_at` and `verified_at` are typed `string | null`: a certificate that is still pending has no dates yet.

- [#14871](https://github.com/spree/spree/pull/14871) [`6990f37`](https://github.com/spree/spree/commit/6990f3730ffad5245dd116b458a7b8ceeb67d310) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Request body types are now generated from the API itself, so every create, update and action method takes exactly the fields its endpoint accepts. Fields the API never accepted are gone from the types, and fields it accepted but the types left out are added. Renamed types keep their old names as deprecated aliases (for example `VariantPrice` is now `PriceParams`, `LineItemInput` is now `LineItemInputParams`). The dashboard now saves the store's digital download limits, which the API used to drop.

  Country and currency codes are typed as the closed `CountryCode` and `CurrencyCode` unions in both requests and responses. Deprecated fields are marked `@deprecated` in the types; the Store SDK keeps them until 6.1, while the Admin and Seller SDKs drop them (address `country_iso`/`state_abbr`, cart `number`, market `country_isos`, import `owner_type`/`owner_id`, payment method `auto_capture`).

- Updated dependencies [[`05d6372`](https://github.com/spree/spree/commit/05d637294259a03b53e1849be6638bcb2b328d14), [`9728851`](https://github.com/spree/spree/commit/9728851b963a288e89f00ab85bcb993d3ebf5293), [`293200e`](https://github.com/spree/spree/commit/293200e34b7f82c94eeaeec95fe34329956619d7), [`614347a`](https://github.com/spree/spree/commit/614347a959b753efa76ed3eff145840856dc009a), [`9736316`](https://github.com/spree/spree/commit/9736316f970de9a8a360a5c88c9d91ef9783727a), [`cbde8fe`](https://github.com/spree/spree/commit/cbde8fef8d27b91ef0cc415f3a7f69135b52113a), [`34b80f0`](https://github.com/spree/spree/commit/34b80f0db561300db3e6982543c7ec724e2f4c03), [`9b5911d`](https://github.com/spree/spree/commit/9b5911d12649671ce9896f28473a2940f9a1cba0), [`6034c11`](https://github.com/spree/spree/commit/6034c11340ddc997e0287935992cc603be3d756e), [`525959d`](https://github.com/spree/spree/commit/525959de11cf10af12fc0936f908ab3af000857f), [`3525c00`](https://github.com/spree/spree/commit/3525c00440076a17cce671f3e20801309d8ba586), [`f508a38`](https://github.com/spree/spree/commit/f508a389f7f09f5ca85bfa32a2dfcec9517ea1bf), [`8dbe607`](https://github.com/spree/spree/commit/8dbe607bdd0c66ecebadb383ea9765ba3a971cbd), [`f184f25`](https://github.com/spree/spree/commit/f184f25097c94977eb930ac34dcbac98ff8ced7d), [`a90a9cc`](https://github.com/spree/spree/commit/a90a9ccc68caff9349af1c0a888e6497f72d7228), [`90af080`](https://github.com/spree/spree/commit/90af080e5e3745423475ef9deef21f4dfc0bb71b), [`5c1eeee`](https://github.com/spree/spree/commit/5c1eeee6b5f2570c34271bcd8fd6c93fa6dbe36e), [`3001ebf`](https://github.com/spree/spree/commit/3001ebf19fa8c361f13a7d627384d4d86a829787), [`6990f37`](https://github.com/spree/spree/commit/6990f3730ffad5245dd116b458a7b8ceeb67d310)]:
  - @spree/admin-sdk@1.0.0-rc.2
  - @spree/dashboard-core@1.0.0-rc.3
  - @spree/dashboard-ui@1.0.0-rc.3

## 1.0.0-rc.2

### Patch Changes

- [#14846](https://github.com/spree/spree/pull/14846) [`dca32db`](https://github.com/spree/spree/commit/dca32dbbca0b72705f89f8afb62721d3c6486728) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Projects that install the dashboard packages from npm now get a single copy of the rich text editor library. `@spree/dashboard` no longer declares its own, looser TipTap ranges next to the exact versions in `@spree/dashboard-ui`, so a newer TipTap release can no longer install beside the pinned one and break type checking.

- [#14845](https://github.com/spree/spree/pull/14845) [`9a0a293`](https://github.com/spree/spree/commit/9a0a293e2e91dccce3024f74013ade4599bbff08) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Fixed type checking in projects that install the dashboard or seller panel with pnpm. The generated route file imported the routes through the package's `node_modules` link, where TypeScript cannot find the dashboard's own dependencies, so `tsc` reported hundreds of "Cannot find module" errors. It now imports them from the installed location again. Under pnpm that location includes the package version, so an upgrade rewrites the import paths in `routeTree.gen.ts`.

- Updated dependencies [[`dca32db`](https://github.com/spree/spree/commit/dca32dbbca0b72705f89f8afb62721d3c6486728), [`9a0a293`](https://github.com/spree/spree/commit/9a0a293e2e91dccce3024f74013ade4599bbff08)]:
  - @spree/dashboard-ui@1.0.0-rc.2
  - @spree/dashboard-core@1.0.0-rc.2

## 1.0.0-rc.1

### Minor Changes

- [#14837](https://github.com/spree/spree/pull/14837) [`3b80c52`](https://github.com/spree/spree/commit/3b80c52d19006dafc717e4004ec9ae4619438b7b) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Changed every type value the APIs send or accept to a short name instead of a Ruby class name: delivery method, digital asset, payout, tax and pickup point providers (`manual`, `internal`, `system`, `file`), order routing strategies (`rules`), custom field definition `resource_type` (`product`, `category`), tag `taggable_type`, the owner and originator types on addresses, refunds and media usage, payment setup session `payment_source_type` (`credit_card`), and type filters such as `type_eq` and `receivable_type_eq`. Removed `integration_class` from the provider listings and the deprecated custom field `type` field (use `field_type`), and corrected the shipping label `owner_type` type to `'fulfillment' | 'return'`.

- [#14784](https://github.com/spree/spree/pull/14784) [`a4baf49`](https://github.com/spree/spree/commit/a4baf4900f24739125d8efceaba5fb7e70a7fea9) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Plugins can now add cards to more detail pages. The admin dashboard has new slots on the seller payout, catalog, price list, promotion, purchase order, stock transfer and webhook endpoint pages, and the catalog, price list and promotion pages now save extension fields bound with `useHostForm()` with the page's own Save button. The seller panel has new slots on its product, order, payout and profile pages, and its product page saves extension fields the same way, under the form key `seller.product`. The slots catalog lists every slot and the context it receives.

- [#14785](https://github.com/spree/spree/pull/14785) [`4bd1741`](https://github.com/spree/spree/commit/4bd1741677b202f11c13b792bf16e62301d2c5cd) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added an email template editor under Settings → Emails → Templates. Merchants edit the emails customers receive, the email layout and shared blocks with a code editor that suggests variables and marks problems by line, next to a live preview (desktop and mobile, email and plain text). Edits save as drafts and go live when published; drafts can be discarded, templates reverted to Spree's default, test emails sent to yourself, and earlier versions restored from the history. A banner shows when a Spree upgrade changed a default the store customized, with a side-by-side comparison. The email settings page gains a Branding card for the colors and font of customer emails, with a preview. `@spree/dashboard-ui` adds a `CodeEditor` (deep import `@spree/dashboard-ui/ui/code-editor`) and a `useDebouncedValue` hook; `@spree/dashboard-core` adds the `EmailTemplate` permission subject.

- [#14816](https://github.com/spree/spree/pull/14816) [`06c5381`](https://github.com/spree/spree/commit/06c53811174fa687f3e250a64799bb6e9cdda8e8) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Settings → Integrations is now a card gallery with tabs, and it lists third-party payment providers next to service integrations. Each card switches its integration or payment method on and off straight away, opens its setup panel, and links to the provider's setup guide when one is declared — on the card and in its setup panel.

- [#14839](https://github.com/spree/spree/pull/14839) [`446d3cb`](https://github.com/spree/spree/commit/446d3cbc71b3ff980d48559317089e13eaab564e) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Changed permission subjects to short names: `/me` returns `product`, `category`, `customer` instead of Ruby class names, and the `Subject` constants, `<Can>` checks and navigation `subject` entries use the same names. Plugins that pass class names (`'Spree::Order'`) to `permissions.can`, `<Can>` or a navigation entry must switch to the short name (`'order'`) or a `Subject` constant. Category checks now work for roles without full access.

- [#14773](https://github.com/spree/spree/pull/14773) [`8f21572`](https://github.com/spree/spree/commit/8f21572de3aff53fa8bb3fd5931f1b44307e7936) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added typed webhook events. `@spree/sdk/webhooks` now maps every event Spree publishes to the record its `data` carries, so checking `event.name` narrows `event.data`, and `constructWebhookEvent` verifies a request and returns the typed event (optionally validated with `webhookEventSchemas` from `@spree/sdk/zod`). `WebhookEvent<Order>` keeps working but is deprecated in favour of `WebhookEvent<'order.placed'>`. The Admin SDK adds `client.webhookEvents.list()`, and the dashboard's webhook event picker now reads that list instead of a hand-kept one.

### Patch Changes

- [#14776](https://github.com/spree/spree/pull/14776) [`9335e9f`](https://github.com/spree/spree/commit/9335e9f694df05f2311e5f369422056080a63f57) Thanks [@mad-eel](https://github.com/mad-eel)! - The New claim dialog now pre-fills each line's refund with what the customer paid for those items after discounts, instead of their list price, which the claim would refuse to refund on a discounted order. The amount follows the claimed quantity until the merchant types one of their own. Code that builds the dialog's lines itself passes `discountedAmount` (the line's `discounted_amount`) in place of `price`, which `ClaimableLine` no longer accepts.

- [#14776](https://github.com/spree/spree/pull/14776) [`9335e9f`](https://github.com/spree/spree/commit/9335e9f694df05f2311e5f369422056080a63f57) Thanks [@mad-eel](https://github.com/mad-eel)! - A received return that is owed nothing, such as a free gift sent back, now offers "Complete return" instead of "Refund". The dialog explains that no money goes back and closes the return without asking for an amount or a refund method.

- [#14818](https://github.com/spree/spree/pull/14818) [`7fa7a64`](https://github.com/spree/spree/commit/7fa7a647d5372641fa45ff6fc9c52892bf791a1c) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added an "Issue store credit" button to Loyalty → Store Credits, so a credit can be issued to any customer without opening their profile first. The page also links to its documentation now.

- [#14799](https://github.com/spree/spree/pull/14799) [`c9d9a2f`](https://github.com/spree/spree/commit/c9d9a2f3e9f37c6a5f9c27d0825e4f505d86f4da) Thanks [@mad-eel](https://github.com/mad-eel)! - The refund dialog says how much tax the pre-filled amount gives back, and the claim dialog pre-fills each line with the tax the customer paid on top of the price. Shipping an exchange whose replacement costs more asks first, because the difference is added to the order as a balance due, and that fee is labelled "Exchange" on the order.

- [#14795](https://github.com/spree/spree/pull/14795) [`3dcc8e9`](https://github.com/spree/spree/commit/3dcc8e9b66b840cd129a38a84bbaccfe1de18f13) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The orders and products tables now search with the `search` filter, since the old `multi_search` alias was removed from the Admin API.

- [#14822](https://github.com/spree/spree/pull/14822) [`a44267d`](https://github.com/spree/spree/commit/a44267ddc5273bc7231d8229b56200c066f6aba9) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Store credits can now be edited and deleted from the Loyalty → Store Credits page, from each row's menu or the credit's panel, matching the gift cards page.

- [#14799](https://github.com/spree/spree/pull/14799) [`c9d9a2f`](https://github.com/spree/spree/commit/c9d9a2f3e9f37c6a5f9c27d0825e4f505d86f4da) Thanks [@mad-eel](https://github.com/mad-eel)! - Admin returns carry `display_refunded_total`. A refunded return's card in the dashboard and the seller panel now shows what was actually refunded instead of what the return was worth, and names both when less went back, for example "Refunded $25.00 of $30.26".

- [#14747](https://github.com/spree/spree/pull/14747) [`a0151c1`](https://github.com/spree/spree/commit/a0151c15a268356f5a5ba236850b8ee7405e9ae7) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Fixed the setup screen of a new project reloading while the merchant was filling it in. The generated route file now refers to installed packages by their stable location, and `spree add` generates it right after installing, so the first dev start has nothing to rewrite. Upgrades also no longer rewrite every line of that file, so its diff shows only the pages an upgrade added.

- Updated dependencies [[`aa69c35`](https://github.com/spree/spree/commit/aa69c35807f4e4801a86aec5a04917da54d6804a), [`fa4730a`](https://github.com/spree/spree/commit/fa4730aa458f35e70503954134a8d913c99e342d), [`06c5381`](https://github.com/spree/spree/commit/06c53811174fa687f3e250a64799bb6e9cdda8e8), [`3b80c52`](https://github.com/spree/spree/commit/3b80c52d19006dafc717e4004ec9ae4619438b7b), [`f52fc12`](https://github.com/spree/spree/commit/f52fc12c788bae7edcba264e43e5da7a6c58f25f), [`9335e9f`](https://github.com/spree/spree/commit/9335e9f694df05f2311e5f369422056080a63f57), [`9335e9f`](https://github.com/spree/spree/commit/9335e9f694df05f2311e5f369422056080a63f57), [`4bd1741`](https://github.com/spree/spree/commit/4bd1741677b202f11c13b792bf16e62301d2c5cd), [`7fa7a64`](https://github.com/spree/spree/commit/7fa7a647d5372641fa45ff6fc9c52892bf791a1c), [`c9d9a2f`](https://github.com/spree/spree/commit/c9d9a2f3e9f37c6a5f9c27d0825e4f505d86f4da), [`3a2a78b`](https://github.com/spree/spree/commit/3a2a78bb43f84a2da1570ebb29c197e6ae1f1c98), [`446d3cb`](https://github.com/spree/spree/commit/446d3cbc71b3ff980d48559317089e13eaab564e), [`c9d9a2f`](https://github.com/spree/spree/commit/c9d9a2f3e9f37c6a5f9c27d0825e4f505d86f4da), [`c9d9a2f`](https://github.com/spree/spree/commit/c9d9a2f3e9f37c6a5f9c27d0825e4f505d86f4da), [`291238d`](https://github.com/spree/spree/commit/291238dfc0b05f9b322f9e51d6cd3737006ba430), [`a0151c1`](https://github.com/spree/spree/commit/a0151c15a268356f5a5ba236850b8ee7405e9ae7), [`f52fc12`](https://github.com/spree/spree/commit/f52fc12c788bae7edcba264e43e5da7a6c58f25f), [`f52fc12`](https://github.com/spree/spree/commit/f52fc12c788bae7edcba264e43e5da7a6c58f25f), [`8f21572`](https://github.com/spree/spree/commit/8f21572de3aff53fa8bb3fd5931f1b44307e7936), [`53d9925`](https://github.com/spree/spree/commit/53d9925440d62343d77efad3c8dc849c4fa54008)]:
  - @spree/admin-sdk@1.0.0-rc.1
  - @spree/dashboard-ui@1.0.0-rc.1
  - @spree/dashboard-core@1.0.0-rc.1

## 1.0.0-beta.8

### Patch Changes

- [#14746](https://github.com/spree/spree/pull/14746) [`3ad9173`](https://github.com/spree/spree/commit/3ad917373f1fc309d10db464dee746b7264a9818) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The setup screen no longer says an installation is already set up when it simply could not check. A rate-limited check shows "Too many attempts" and a failed one shows "Couldn't check setup", each with a retry button; "Setup is not available" now appears only when the server confirms setup is done. The setup status is also no longer re-checked every time the browser tab regains focus.

- Updated dependencies []:
  - @spree/dashboard-core@1.0.0-beta.8
  - @spree/dashboard-ui@1.0.0-beta.8

## 1.0.0-beta.7

### Patch Changes

- [`928c1ba`](https://github.com/spree/spree/commit/928c1bac9370491fa45a3a38062550b0e98cb95a) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Fixed the dashboard failing to start in newly created projects.

  Since 1.0.0-beta.4, a fresh project's dashboard stopped before rendering with `SyntaxError: ... does not provide an export named 'useSyncExternalStore'`. The store setup form had switched to deep imports into `@spree/dashboard-ui` and `@spree/dashboard-core`, which makes Vite handle Base UI in a way that leaves one of its dependencies unconverted. The form uses the package entry points again. Base UI returns to 1.8.0; the 1.5.0 pin in the previous release did not help.

- Updated dependencies [[`928c1ba`](https://github.com/spree/spree/commit/928c1bac9370491fa45a3a38062550b0e98cb95a)]:
  - @spree/dashboard-core@1.0.0-beta.7
  - @spree/dashboard-ui@1.0.0-beta.7

## 1.0.0-beta.6

### Patch Changes

- [`0b50f65`](https://github.com/spree/spree/commit/0b50f65410a80a30110b61fd0f13674366243f19) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Held Base UI at 1.5.0 so a scaffolded dashboard starts.

  `@base-ui/react` 1.6.0 moved to `@base-ui/utils` 0.3.x, which added a `useStore` helper importing `useSyncExternalStore` **by name** from the CommonJS `use-sync-external-store` shim. Vite converts CommonJS while prebundling an ordinary dependency, but `@spree/dashboard-ui` ships source: in the Spree monorepo it is a workspace link that Vite crawls as application source, while an installed copy lives in `node_modules` and is not crawled. That file then reaches the browser with the named CommonJS import intact and the dashboard fails with a `SyntaxError` before rendering.

  1.5.0 pins `@base-ui/utils` 0.2.9, which has no such file. The previous release pinned 1.8.0 — exact, but on the wrong side of the change — so this supersedes it.

- [`3bc3e01`](https://github.com/spree/spree/commit/3bc3e01f67d1ec7b6cd8a7f03f7b6ef24d276d5f) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Pinned every `@spree/dashboard-ui` dependency to an exact version.

  The package ships source rather than a bundle, so its dependencies are compiled into each consuming app by that app's own Vite. A floating range means a scaffolded project installs whatever those packages published most recently, not what Spree built and tested against — which is how a Base UI release that had never been tested here reached users and stopped the dashboard from starting.

  `recharts` moves to 3.10.1 as part of this: 3.8.1 pinned `reselect` 5.1.1, which published without the provenance its predecessors had, so the workspace's `no-downgrade` trust policy refuses it. 3.10.1 resolves `reselect` 5.2.0, which carries provenance again. `react-redux` is overridden to 9.3.0 for the same reason — 9.2.0 dropped the provenance 9.1.0 had, and recharts' own range accepts 9.3.0.

  Every other pin records the version already installed, so nothing else about the tree changes.

- Updated dependencies [[`0b50f65`](https://github.com/spree/spree/commit/0b50f65410a80a30110b61fd0f13674366243f19), [`3bc3e01`](https://github.com/spree/spree/commit/3bc3e01f67d1ec7b6cd8a7f03f7b6ef24d276d5f)]:
  - @spree/dashboard-ui@1.0.0-beta.6
  - @spree/dashboard-core@1.0.0-beta.6

## 1.0.0-beta.5

### Patch Changes

- [`35fb9e8`](https://github.com/spree/spree/commit/35fb9e8868718420bab03142b2d9990fefa18dc7) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Pinned Base UI to an exact version so a scaffolded dashboard boots.

  `@base-ui/react` was caret-ranged, so every new project installed whatever Base UI had published most recently rather than the version Spree tested against. `@base-ui/utils` 0.3.0 added a `useStore` helper that imports `useSyncExternalStore` by name from the CommonJS `use-sync-external-store` shim. Vite converts that during prebundling for an ordinary dependency, but `@spree/dashboard-ui` ships source, so an installed copy reached the browser with the named CommonJS import intact and the dashboard failed to start with a `SyntaxError`.

  The monorepo's committed lockfile hid this — only fresh installs floated onto the newer Base UI. It is now pinned exactly, in the packages and as a workspace override, and the monorepo runs the same version a scaffold installs.

- Updated dependencies [[`35fb9e8`](https://github.com/spree/spree/commit/35fb9e8868718420bab03142b2d9990fefa18dc7)]:
  - @spree/dashboard-ui@1.0.0-beta.5
  - @spree/dashboard-core@1.0.0-beta.5

## 1.0.0-beta.4

### Minor Changes

- [#14716](https://github.com/spree/spree/pull/14716) [`9cd3d42`](https://github.com/spree/spree/commit/9cd3d42efa3aaf9297dd574a7d960f92a60b17e9) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Host apps that build their own screens on the dashboard packages can now import the sign-in building blocks directly: `@spree/dashboard/components/spree/auth-shell` (`AuthShell`), `@spree/dashboard/hooks/use-auth-providers` (`useAuthProviders`, plus `authCallbackErrorKey` for the errors the SSO callback redirects back with) and `@spree/dashboard/schemas/auth` (the auth form schemas). The `admin.fields.setup.*` translations moved to `@spree/dashboard-core`, so `StoreSetupFields` renders translated outside the full dashboard too.

### Patch Changes

- [#14730](https://github.com/spree/spree/pull/14730) [`6742c1a`](https://github.com/spree/spree/commit/6742c1a868acc124b1773be8db187c7f512aa040) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Fixed the Edit prices grid on a market with a comma decimal saving a typed `19.50` as 1950. A period followed by anything other than three digits is now read as a decimal point, and the grid shows exactly the amount it will save.

- [#14717](https://github.com/spree/spree/pull/14717) [`c2d6f40`](https://github.com/spree/spree/commit/c2d6f4091dadeefc20539e20cb91b788e490d03a) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `@spree/dashboard-core` now exposes `@spree/dashboard-core/client` (`adminClient`) and `@spree/dashboard-core/api-client` (`setApiClient`), so a small app that only needs the Admin API client and sign-in no longer bundles the whole framework through the package entry point. `StoreSetupFields` imports only the modules it uses, cutting a minimal app that mounts it from about 2.2 MB to 0.9 MB of JavaScript.

- [#14727](https://github.com/spree/spree/pull/14727) [`a862b80`](https://github.com/spree/spree/commit/a862b80014fc5aa8ecddca1008917eda9f17635f) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The dashboard now refers to customers by their 6.0 class name, `Spree::Customer`, instead of the pre-6.0 `Spree::User`. This fixes the Customers list's Tags filter, which always showed "No results", along with customer permission checks and customer custom fields. `client.customFields('Spree::Customer', id)` is now supported; `'Spree::User'` keeps working until 6.1.

- [#14721](https://github.com/spree/spree/pull/14721) [`5f2b412`](https://github.com/spree/spree/commit/5f2b412966a3beb29ceab3e53064e00aec5ee93a) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - An exchange's replacement fulfillment, its packing slip and the Exchanges card now name the replacement product instead of the original one.

- [#14691](https://github.com/spree/spree/pull/14691) [`86d4b93`](https://github.com/spree/spree/commit/86d4b93193e9ee3537d61601a1b8f975f6cba679) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added a "no store access" screen for admins who sign in without a role on any store, replacing the sign-in redirect loop they hit before. Hosts can replace the screen by registering on the new `no_store_access` slot (`NO_STORE_ACCESS_SLOT` and `NoStoreAccessSlotContext` from `@spree/dashboard-core`).

- [#14676](https://github.com/spree/spree/pull/14676) [`854ebfe`](https://github.com/spree/spree/commit/854ebfe510cfded6d574485bb090e9a33e27e78d) Thanks [@RomanMaluf-Vaypol](https://github.com/RomanMaluf-Vaypol)! - Added a complete Spanish (mostly Rioplatense/voseo) translation bundle for the admin dashboard. The language picker now lists "Español" with every framework and page string covered — the dashboard and dashboard-core ships matching `es.json` files with full key parity against `en.json`.

- [#14736](https://github.com/spree/spree/pull/14736) [`e601826`](https://github.com/spree/spree/commit/e601826eb3cc701bc918ae7ddb9c2c52598e02d7) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Invitation listings no longer include `acceptance_url`, because the link carries the token that accepts the invitation. Fetch it on demand with `invitations.acceptanceLink(id)` (and `sellers.invitations.acceptanceLink(sellerId, id)` in the Admin SDK), which needs write access. The "Copy invitation link" actions in the dashboard and the seller panel now use it.

- Updated dependencies [[`349dddf`](https://github.com/spree/spree/commit/349dddfb537dad5b82aa50a2409bd3d0d0918756), [`d065d0b`](https://github.com/spree/spree/commit/d065d0b793046cacc671f0d5297990b9ac600ab7), [`9e41f7d`](https://github.com/spree/spree/commit/9e41f7da03a9fd87050a78033620225922574d14), [`9cd3d42`](https://github.com/spree/spree/commit/9cd3d42efa3aaf9297dd574a7d960f92a60b17e9), [`6742c1a`](https://github.com/spree/spree/commit/6742c1a868acc124b1773be8db187c7f512aa040), [`c2d6f40`](https://github.com/spree/spree/commit/c2d6f4091dadeefc20539e20cb91b788e490d03a), [`741345d`](https://github.com/spree/spree/commit/741345da3694a761b842f08ba4913abc9e23910a), [`a862b80`](https://github.com/spree/spree/commit/a862b80014fc5aa8ecddca1008917eda9f17635f), [`5f2b412`](https://github.com/spree/spree/commit/5f2b412966a3beb29ceab3e53064e00aec5ee93a), [`86d4b93`](https://github.com/spree/spree/commit/86d4b93193e9ee3537d61601a1b8f975f6cba679), [`854ebfe`](https://github.com/spree/spree/commit/854ebfe510cfded6d574485bb090e9a33e27e78d), [`61f902f`](https://github.com/spree/spree/commit/61f902f57228177e2944207f88508e235a030c9e), [`e601826`](https://github.com/spree/spree/commit/e601826eb3cc701bc918ae7ddb9c2c52598e02d7)]:
  - @spree/admin-sdk@1.0.0-beta.3
  - @spree/dashboard-core@1.0.0-beta.4
  - @spree/dashboard-ui@1.0.0-beta.4

## 1.0.0-beta.3

### Patch Changes

- [#14644](https://github.com/spree/spree/pull/14644) [`6723b99`](https://github.com/spree/spree/commit/6723b99bdf8453f6e3a2a6666211f69d658f566e) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - First-run setup offers to load sample data. The load runs in the background once the admin account exists, so a fresh install gets demo products without a command line.

- [#14667](https://github.com/spree/spree/pull/14667) [`53008b4`](https://github.com/spree/spree/commit/53008b4a30eeca633206e726f0303f1f8c0673d3) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Re-export the framework and the design system, so an application has one import to remember.

  `@spree/dashboard` and `@spree/seller-dashboard` now expose everything from `@spree/dashboard-core` and `@spree/dashboard-ui`, and a host app writing its own pages no longer has to work out which package `useStore`, `Button` or `defineTable` lives in. Both packages stay importable directly, which is what a distributed plugin still does — it extends the shell rather than shipping it.

  A few names exist in both packages, where the design system ships a presentational component and the framework wraps it with data. `export *` drops such a name rather than picking one, so `ResourceCombobox`, `ResourceMultiAutocomplete`, `Slot`, `StatusCard` and `DateRange` resolved to the design system's version and the data-fetching one was unreachable through the shell. They are now re-exported explicitly, and a test fails when a new duplicate appears.

- Updated dependencies [[`20b5c2e`](https://github.com/spree/spree/commit/20b5c2e4fd50a83865d119e412caad1d2ad3bdad), [`6723b99`](https://github.com/spree/spree/commit/6723b99bdf8453f6e3a2a6666211f69d658f566e)]:
  - @spree/admin-sdk@1.0.0-beta.2
  - @spree/dashboard-core@1.0.0-beta.3
  - @spree/dashboard-ui@1.0.0-beta.3

## 1.0.0-beta.2

### Minor Changes

- Removed the address map from the design system.

  The map was rendered on one card — a seller's billing and returns addresses — and could not plot anything, because Spree addresses carry no coordinates. It also cost every dashboard user around a megabyte of MapLibre in the main bundle.

  Its `?worker&url` import made the package impossible to install, too: Vite's dependency optimizer cannot resolve that specifier inside `node_modules`, so any project depending on `@spree/dashboard-ui` failed to start its dev server. Projects on the previous release should upgrade.

### Patch Changes

- Updated dependencies []:
  - @spree/dashboard-ui@1.0.0-beta.2
  - @spree/dashboard-core@1.0.0-beta.2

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

- [#14430](https://github.com/spree/spree/pull/14430) [`9a4eb46`](https://github.com/spree/spree/commit/9a4eb466c2698d15d735c06e4b5faf984bb63dd2) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Order numbers are now configurable from the dashboard.

  **Settings → Store → Order numbers** controls how document numbers are shaped: the numbering format (sequential or random), the order number prefix and suffix, and the value the sequence starts at. A live preview shows what the next number will look like.

  Sequential numbering is the new default — orders count up from 1001 (`R1001`, `R1002`) instead of carrying nine random digits. Merchants who would rather not disclose their order volume can switch the format back to random. Either way, changes apply to future orders only; numbers already issued never change.

  `StoreUpdateParams` and the `Store` type gain `preferred_document_number_format`, `preferred_order_number_prefix`, `preferred_order_number_suffix` and `preferred_order_number_sequence_start`.

- [#14489](https://github.com/spree/spree/pull/14489) [`889a8cf`](https://github.com/spree/spree/commit/889a8cfd24443710cfff5a7d30fbe83d65148cac) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Media library. Every image and video in a store now lives in one place under Products → Media: browse it, search by file name, filter by type or by whether a file is in use, and upload files before deciding where they go. Picking a file from the library reuses it rather than copying it, so the same photo on three products is one file in storage.

  The library is reachable from everywhere media is set. The product gallery gains "Add from library", category, collection and seller image fields gain "Choose from library", and the rich text editor can embed an image in a description for the first time. Category and collection images now appear in the library too, so a file uploaded there can be reused anywhere else.

  Every file shows where it is used before it is deleted, and deleting one that is still in use removes it from those places once the merchant confirms.

  New in `@spree/admin-sdk`: the `media` resource (`list`, `get`, `create`, `update`, `delete`, `usage`), `source_media_id` on product media creation for reuse, and `signed_id`, `embed_url`, `filename`, `content_type`, `byte_size` and `attached` on the admin media payload.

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

- [#14457](https://github.com/spree/spree/pull/14457) [`676aa0d`](https://github.com/spree/spree/commit/676aa0dee62a26944cb0a2c83273b149ba922b8a) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Product galleries can hold video.

  A media item now says what it is through `media_type`. `video` is a file you upload and serve yourself; `external_video` is a YouTube or Vimeo link. Both sit in the same gallery as images and reorder alongside them.

  Spree reads the link when it is saved and rejects anything it cannot embed, so the media object comes back carrying `video_provider`, `video_embed_url`, `video_url` and `poster_url` — a storefront embeds a video without parsing links itself. A video's sized URLs resolve to its poster, so a gallery written for images still renders the right still.

  `MediaCreateParams` and `MediaUpdateParams` accept `media_type`, `external_video_url`, `poster_signed_id` and the focal point. The `type` parameter, which named an internal Ruby class, is gone — `media_type` replaces it.

  A video carries a **poster** — the still shown before it plays. Upload one with `poster_signed_id`, or leave it off and a YouTube link falls back to the provider's own image. Spree does not extract a frame from an uploaded file, so hosted video and Vimeo links want a poster.

  In the dashboard, video files upload through the same drop zone as images, an "Add video link" button takes a YouTube or Vimeo URL, and the media editor plays the video back and takes a poster the merchant uploads. The editor also gains a focal-point picker: click the spot on an image that must stay in frame when a storefront crops it.

  Choosing which variants a media item represents happens in one place — the media editor on the product. The unmounted variant-side gallery picker has been removed; it was a second way to edit the same thing.

- [#14462](https://github.com/spree/spree/pull/14462) [`abc6e22`](https://github.com/spree/spree/commit/abc6e22cb60ea305a83583ded0b999458b2c9cbd) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Which address a sale's tax is computed from is now a store setting rather than a global one. `preferred_tax_using_ship_address` can be read and written through the Admin API, and merchants can change it under Settings → Store in the Payments card. The default is unchanged: tax follows the shipping address.

### Patch Changes

- [#14633](https://github.com/spree/spree/pull/14633) [`c0f6ccd`](https://github.com/spree/spree/commit/c0f6ccd1c5e9df5d1dbb93d1aff9e4180d3979ea) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Fix the dashboard date range picker remembering "Last 30 days" after another preset is chosen.

  The trigger label lived in local state that reset whenever analytics refetch replaced the page. It now follows the selected dates, so Last 90 days stays selected after the figures update.

- [#14413](https://github.com/spree/spree/pull/14413) [`99573b0`](https://github.com/spree/spree/commit/99573b0c717225e652e6d449b4b85f1e10f3600b) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Edit the admin profile in a dialog opened from the user menu instead of a settings page. The `/settings/profile` route is removed; `TopBar` takes an `onEditProfile` handler and hides the menu item when none is supplied.

- [#14429](https://github.com/spree/spree/pull/14429) [`226557b`](https://github.com/spree/spree/commit/226557b21cc0870ee3803cdc617a2735311d9d9f) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Align status badge colours with the Geist colour system: each of the success, warning, destructive and info variants now pairs a tint with a matching reading colour from the same hue, in both light and dark themes, and every variant meets WCAG AA against its own fill. Fixes a `warning` badge that changed colour entirely on hover, and an outline badge whose border never rendered.

- [#14637](https://github.com/spree/spree/pull/14637) [`9b8a7d5`](https://github.com/spree/spree/commit/9b8a7d57967ec31659959547555dde6780e8ef10) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Keep list and quote toolbar buttons working after the TipTap 3.31 pin. Two copies of prosemirror-model made wrap throw; pinning one version (and deduping it in the Vite plugin) restores the stock TipTap commands. Enter still persists as its own paragraph.

- [#14532](https://github.com/spree/spree/pull/14532) [`be76364`](https://github.com/spree/spree/commit/be76364d999fcffeeedd8f980da1a581db62f4a1) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Stop the admin sidebar's Cmd/Ctrl+B shortcut from firing while typing, and restore list, quote and link styling plus live toolbar states in the rich-text editor.

- [#14376](https://github.com/spree/spree/pull/14376) [`a52a6da`](https://github.com/spree/spree/commit/a52a6da42f5c456e889f8bba12ee7194934289b1) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Dashboard features from the 6.0 core rewrite:

  - Delivery method editor: Conditions section (eligibility rules), pickup stock-location picker, calculator preferences through the shared preferences form.
  - Order page: discount code card (apply a typed code or pick a coupon promotion; pending codes show when they'll take effect) and a live computed-amount preview for percent manual discounts.
  - Webhook endpoint event catalog lists `order.placed`; delivery zones request members via `expand`.

- [#14461](https://github.com/spree/spree/pull/14461) [`32d4db9`](https://github.com/spree/spree/commit/32d4db9cdb027d9fb59e18807b26c0aa6ceb48ad) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Store credits no longer carry a category. `client.storeCreditCategories` and the `StoreCreditCategory` type are removed, `category_id` is no longer accepted or returned on customer store credits, and the dashboard's issue/edit store credit dialogs drop the category picker — the memo is the place to record why a credit was issued.

- [#14530](https://github.com/spree/spree/pull/14530) [`5d3520d`](https://github.com/spree/spree/commit/5d3520d800a1dbd6f07bb212eb41247ad375432c) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Show why an order tax line is zero.

  The Taxes card now names the treatment (buyer exempt, zero-rated, and the
  other recorded reasons) and, when the buyer is exempt, the certificate that
  made it so. A completed order with no matching rate says so instead of
  looking like a draft that has not been taxed yet, and the Summary card keeps
  its tax row at zero so an exempt sale is still visible there.

- [#14594](https://github.com/spree/spree/pull/14594) [`4156d50`](https://github.com/spree/spree/commit/4156d50a142497858377e3159a1c2c28182cb978) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Stop the translations editor marking itself dirty on open, and refresh the translations page after a save or a catalog edit.

  The rich-text cell was treating TipTap's mount-time paragraph wrap as an unsaved change against descriptions stored as plain text. Translation queries now share one cache prefix so saving a translation, editing the source record, or importing a translations CSV invalidates the coverage grid instead of leaving it stale.

- Updated dependencies [[`9cee487`](https://github.com/spree/spree/commit/9cee487fdce34c5f2ec873fc1d965196bd716663), [`4df88ac`](https://github.com/spree/spree/commit/4df88ac684688e65623703544686c6043a8ed816), [`6d4fe64`](https://github.com/spree/spree/commit/6d4fe64a1444bc42338942025a4ed1d5788cb9d7), [`67594a5`](https://github.com/spree/spree/commit/67594a56921fbc5d584b371ede94b0b83f2035ea), [`a8b11ec`](https://github.com/spree/spree/commit/a8b11ecb409a04c8d48ec6d64892ffa3bd6dacf7), [`fdd88eb`](https://github.com/spree/spree/commit/fdd88eb3d2d7ac36a710a2af38593a8f4c83f2bf), [`c0f6ccd`](https://github.com/spree/spree/commit/c0f6ccd1c5e9df5d1dbb93d1aff9e4180d3979ea), [`99573b0`](https://github.com/spree/spree/commit/99573b0c717225e652e6d449b4b85f1e10f3600b), [`3a1ac28`](https://github.com/spree/spree/commit/3a1ac2851a59cf0e498af27a60e70caac3a5788e), [`027ed08`](https://github.com/spree/spree/commit/027ed08056df9608554c80e343cdf24d6699d9f5), [`226557b`](https://github.com/spree/spree/commit/226557b21cc0870ee3803cdc617a2735311d9d9f), [`eb59f05`](https://github.com/spree/spree/commit/eb59f05f18dc98b62413ca80cc0061dfafd08ef7), [`9a4eb46`](https://github.com/spree/spree/commit/9a4eb466c2698d15d735c06e4b5faf984bb63dd2), [`38207ce`](https://github.com/spree/spree/commit/38207ceca55aaa1ac7606a2aca3098c441c77758), [`889a8cf`](https://github.com/spree/spree/commit/889a8cfd24443710cfff5a7d30fbe83d65148cac), [`8e5dc20`](https://github.com/spree/spree/commit/8e5dc20147ff24f53dd73b506c3f06a074d3d302), [`676aa0d`](https://github.com/spree/spree/commit/676aa0dee62a26944cb0a2c83273b149ba922b8a), [`9b8a7d5`](https://github.com/spree/spree/commit/9b8a7d57967ec31659959547555dde6780e8ef10), [`be76364`](https://github.com/spree/spree/commit/be76364d999fcffeeedd8f980da1a581db62f4a1), [`7e35951`](https://github.com/spree/spree/commit/7e35951361a6cee7b735640b0228710928719fee), [`496431d`](https://github.com/spree/spree/commit/496431d8e902269b8a5b05c9f2393eafc7e6b78b), [`a52a6da`](https://github.com/spree/spree/commit/a52a6da42f5c456e889f8bba12ee7194934289b1), [`0f22450`](https://github.com/spree/spree/commit/0f224508b3d270aaa9899a508966a27c37f873ed), [`da49f27`](https://github.com/spree/spree/commit/da49f27a5da1e40dbd4ce0901f8d4b21573d98df), [`32d4db9`](https://github.com/spree/spree/commit/32d4db9cdb027d9fb59e18807b26c0aa6ceb48ad), [`abc6e22`](https://github.com/spree/spree/commit/abc6e22cb60ea305a83583ded0b999458b2c9cbd), [`3473696`](https://github.com/spree/spree/commit/3473696bb08408addca8ef4665748c694b64b6d1), [`4156d50`](https://github.com/spree/spree/commit/4156d50a142497858377e3159a1c2c28182cb978)]:
  - @spree/dashboard-core@1.0.0-beta.1
  - @spree/admin-sdk@1.0.0-beta.1
  - @spree/dashboard-ui@1.0.0-beta.1

## 0.13.1

### Patch Changes

- [#14363](https://github.com/spree/spree/pull/14363) [`705e515`](https://github.com/spree/spree/commit/705e515ac881d071f45c768359380bd0ea5d23bd) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The import and export buttons now pass the API type shorthand (`"products"`, `"customers"`, `"orders"`, `"coupon_codes"`) instead of the Ruby class name, and the import wizard reads the shorthand the API returns. Values in the older `Spree::Imports::Products` form are still understood, so an import opened from a cached payload keeps rendering its type and "view records" link correctly.

- [#14353](https://github.com/spree/spree/pull/14353) [`8bf0dd0`](https://github.com/spree/spree/commit/8bf0dd070c9369549c54a9233bca97111d7aff11) Thanks [@ifizza](https://github.com/ifizza)! - Searchable and sortable custom fields now appear as first-class product table columns. Definitions can be marked searchable/sortable from the definition form, and the new `metafieldColumns` prop on `ResourceTable` merges them into the column selector, the Sort dropdown, and the filter panel — with operators matching each field type. `ColumnDef` gains an `expand` field so a visible column can declare the association the list request must expand.

- Updated dependencies [[`8bf0dd0`](https://github.com/spree/spree/commit/8bf0dd070c9369549c54a9233bca97111d7aff11), [`f811d1e`](https://github.com/spree/spree/commit/f811d1ee5f604e24f86aa59be3317f87627fe3c7), [`8bf0dd0`](https://github.com/spree/spree/commit/8bf0dd070c9369549c54a9233bca97111d7aff11), [`705e515`](https://github.com/spree/spree/commit/705e515ac881d071f45c768359380bd0ea5d23bd), [`705e515`](https://github.com/spree/spree/commit/705e515ac881d071f45c768359380bd0ea5d23bd), [`f811d1e`](https://github.com/spree/spree/commit/f811d1ee5f604e24f86aa59be3317f87627fe3c7)]:
  - @spree/admin-sdk@0.8.1
  - @spree/dashboard-core@0.13.1
  - @spree/dashboard-ui@0.13.1

## 0.13.0

### Minor Changes

- [#14342](https://github.com/spree/spree/pull/14342) [`202d846`](https://github.com/spree/spree/commit/202d846374270c75e19b23cea5498ea559577f67) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Add per-channel order routing rule management. `@spree/admin-sdk` gains `channels.orderRoutingRules.{list,get,create,update,delete}` (nested under `/channels/:channel_id/order_routing_rules`) plus `orderRoutingRules.types()` for rule-kind discovery; the admin `Store` type now exposes `preferred_order_routing_strategy`. The dashboard's channel edit sheet embeds a routing-rules editor — drag-to-reorder priority, per-rule active toggles, an "Add rule" picker fed by the types endpoint (offering only kinds not yet on the channel; rule kinds are unique per channel), and schema-driven preference forms for rule kinds that declare preferences. The editor renders only when the channel's effective routing strategy is Rules. `Subject.OrderRoutingRule` is available for permission checks.

- [#14341](https://github.com/spree/spree/pull/14341) [`dc33237`](https://github.com/spree/spree/commit/dc332372b918ffeb92252c33372a1d71a221a7d4) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Improve editing of quantity-bounded price rules. A blank upper-bound preference (`max_quantity`, `max_uses`, `maximum_amount`, …) now shows "Unlimited" instead of an empty required-looking field across every preferences form. The Volume price rule gains a dedicated editor that renders minimum quantity before maximum, so a case-pack minimum reads in a natural order.

### Patch Changes

- Updated dependencies [[`202d846`](https://github.com/spree/spree/commit/202d846374270c75e19b23cea5498ea559577f67), [`dc33237`](https://github.com/spree/spree/commit/dc332372b918ffeb92252c33372a1d71a221a7d4)]:
  - @spree/admin-sdk@0.8.0
  - @spree/dashboard-core@0.13.0
  - @spree/dashboard-ui@0.13.0

## 0.12.0

### Minor Changes

- [#14339](https://github.com/spree/spree/pull/14339) [`b71e613`](https://github.com/spree/spree/commit/b71e61326289d7ef4038a4bd55f353569a242d52) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Re-export the plugin facade (`defineDashboardPlugin` and its types) from `@spree/dashboard`, so host apps can register in-app customizations without declaring `@spree/dashboard-core` as a direct dependency. Distributed plugins keep importing from `@spree/dashboard-core/plugin`.

### Patch Changes

- Updated dependencies []:
  - @spree/dashboard-core@0.12.0
  - @spree/dashboard-ui@0.12.0

## 0.11.0

### Minor Changes

- Manage channel binding for publishable API keys. The create dialog offers an optional channel select (defaulting to all channels) when the key type is publishable, and the publishable keys table gains a Channel column showing each key's bound channel or "All channels".

## 0.10.3

### Patch Changes

- Refresh resource lists when a CSV import finishes. Imports create records server-side outside any tracked mutation, and the list under the import wizard stays mounted — so it kept serving the pre-import cache. The import's target resources (plus option types and categories for product imports) and the imports history are now invalidated whenever the poll observes the run finishing, including failed and retried runs.

## 0.10.2

### Patch Changes

- Fix the product edit form collapsing multi-paragraph descriptions on reload. The description editor now hydrates from the API's `description_html` field instead of the tag-stripped plain-text `description`, so paragraphs, line breaks, and inline formatting survive save and reload cycles.
