# @spree/server

Server-side TypeScript for [Spree](https://spreecommerce.org). `@spree/server/db` reads a Spree database directly, through typed [Drizzle](https://orm.drizzle.team) models and a read-only connection. Use it in scripts and handlers that run next to your Spree server and would otherwise make many Admin API calls.

> **Unstable.** The models follow the database schema of the Spree release they ship with, and may change in a minor release. Keep `@spree/server` on the same version as your Spree gems; `spree upgrade` moves both in a project's root and its dashboards. If a script has a `package.json` of its own, update it yourself.

It runs on Node.js 20.19 or later (22.12 or later on version 22), with PostgreSQL. Never import it in code that runs in a browser.

## Install

```bash
npm install @spree/server drizzle-orm@1.0.0-rc.6 zod
```

Drizzle 1.0 is a release candidate, so the version is exact.

## Read records

```ts
import { createReadOnlyDb, orderFilters, type OrderId } from '@spree/server/db'

const db = createReadOnlyDb()

async function loadOrder(id: OrderId) {
  const order = await db.query.orders.findFirst({
    where: { id, ...orderFilters.complete },
    with: { lineItems: { with: { variant: true } }, customer: true },
  })

  order?.completedAt // a Date
  order?.total // '129.9900', a string
  order?.storeId // 'store_…', the id the API shows
}

// A script closes the connection when it is done.
await db.$client.end()
```

The connection uses the variables your Spree server uses: `DATABASE_URL`, or `DATABASE_HOST`, `DATABASE_PORT`, `DATABASE_USERNAME` and `DATABASE_NAME`. It opens two connections at most; pass `max` to change that.

The Node.js driver does not try an encrypted connection by itself, as Rails does. If your database requires one, add `?sslmode=require` to `DATABASE_URL`; Rails accepts it too. `sslmode=prefer` works like `require` here, and `sslmode=allow` connects without encryption. As in Rails, none of the three checks the server's certificate; across a network you do not control, use `sslmode=verify-full`.

Connect to PostgreSQL directly. A connection pooler such as PgBouncer does not pass on the read-only setting, so a connection through one is refused.

Things to know:

- **It only reads.** A write fails, so you cannot change data by mistake. Code that sets out to can still turn this off; to rule that out, connect as a PostgreSQL user that may only read. Create and change records through the Admin API, which runs Spree's validations and workflows.
- **It checks no permissions.** A query returns any row that matches, staff notes included, whoever asked for it. Check what a person may see before you show them a record.
- **Names are camelCase.** The API and event payloads say `completed_at`; the model says `completedAt`.
- **IDs are prefixed strings,** such as `or_UkLWZg9DAJ`, in results and in filters. An ID from an event or the API goes straight into a query.
- **Amounts are strings.** Never turn one into a number to calculate with it.
- **Type names follow Spree's own classes.** If your app replaces the customer or the staff class (`Spree.customer_class`, `Spree.admin_user_class`), pass it to the connection; see [Use your own customers or staff table](#use-your-own-customers-or-staff-table).
- **Who did something needs the type stored with it.** Records from before Spree 6.0 have an ID in columns such as `created_by_id` but no type until you run `rake spree:upgrade:backfill_actor_types`, a step of the upgrade to 6.0. Until then, relations such as `createdByAdminUser` are empty for them, and the ID has no prefix.
- **Related records come in no particular order,** even where Rails sorts them. Sort in the query: `with: { variants: { orderBy: { position: 'asc' } } }`.
- **Statuses are typed with the ones Spree ships.** A status your app or an extension adds is returned, but its type does not name it.
- **Times have milliseconds, the database has microseconds.** A record's `updatedAt` is therefore slightly earlier than the stored value: filtering for exactly that time finds nothing, and filtering for later times returns the same record again. A script that remembers where it stopped must accept a record twice.
- **A query can return deleted records.** Relations leave them out the way Spree does, but a query that starts from products, variants or addresses does not. Add `notDeleted`:

  ```ts
  import { notDeleted } from '@spree/server/db'

  await db.query.variants.findMany({ where: { ...notDeleted, trackInventory: true } })
  ```

- **`viewableId`, `ownerId` and other keys that can point at several tables need their type.** Select `viewableType` as well, and `viewableId` is the whole ID, such as `prod_UkLWZg9DAJ`. Alone it has no prefix. In a filter, give both: `{ viewableType: 'product', viewableId: productId }`. The relations that load the record (`viewableProduct`, `ownerCustomer`) also return a deleted one.
- **`preferences` holds only the settings that were saved.** Read them with their Zod schema, which adds the defaults: `storePreferences.parse(store.preferences ?? {})`. See [Settings](#settings).

## Settings

Spree saves only some of a record's settings, so `preferences` alone is incomplete. Read it with the [Zod](https://zod.dev) schema of the model. The schema fills in Spree's defaults, adds the prefix to IDs and gives each setting its type:

```ts
import { storePreferences } from '@spree/server/db'

const store = await db.query.stores.findFirst()
const settings = storePreferences.parse(store?.preferences ?? {})

settings.weightUnit // 'g' | 'kg' | 'lb' | 'oz'
settings.guestCheckout // true, unless someone turned it off
```

There is one for channels, markets and business entities too: `channelPreferences`, `marketPreferences`, `businessEntityPreferences`.

The settings of a rule, an import, an export or a seller requirement depend on its `type`, so there is a schema for each:

```ts
import { promotionRulePreferences } from '@spree/server/db'

for (const rule of promotion.promotionRules) {
  if (rule.type === 'item_total') {
    const { amountMin } = promotionRulePreferences.item_total.parse(rule.preferences ?? {})
  }
}
```

Promotions and delivery methods each have calculators of their own, some with the same name: `calculatorPreferences.promotion_action.flat_rate` and `calculatorPreferences.delivery_method.flat_rate`.

Things to know:

- **`parse` throws when a stored value does not fit the setting.** Use `safeParse` to handle that yourself.
- **A calculator's `currency` can be `null`.** Spree then uses the store's default currency.
- **A store's `timezone` is the one saved with the store.** Spree saves it when it creates a store. A row you inserted yourself without one reads as `UTC`, whatever `config.time_zone` says in Rails.
- **A filter in SQL uses the stored name and value:** `` sql`${stores.preferences} ->> 'guest_checkout' = 'true'` ``. A setting that is not stored is `NULL` there, not its default.
- **Add your app's own settings with `extend`.** `parse` leaves out a setting the schema does not have:

  ```ts
  import { z } from 'zod'

  const ownPreferences = storePreferences.extend({
    loyaltyProgramEnabled: z.boolean().default(false),
  })
  ```

Settings that hold a secret, and those of payment methods and integrations, are left out.

## Custom fields

```ts
import { customFieldValue } from '@spree/server/db'

const product = await db.query.products.findFirst({
  where: { id },
  with: { customFields: { with: { customFieldDefinition: true } } },
})

for (const field of product?.customFields ?? []) {
  const { namespace, key } = field.customFieldDefinition!
  console.log(`${namespace}.${key}`, customFieldValue(field))
}
```

`field.value` is the stored text. `customFieldValue()` gives it the form the API returns: a boolean, the parsed JSON, or a list for a choice field that takes several. A number stays text, like an amount.

This returns every field, including the ones only staff can see. To load the ones shoppers see, add `where: { customFieldDefinition: { storefrontVisible: true } }`. To find records by a field, filter through the relation:

```ts
await db.query.products.findMany({
  where: {
    customFields: { value: 'Oak', customFieldDefinition: { namespace: 'specs', key: 'material' } },
  },
})
```

## IDs in other systems

An external reference holds the ID a record has in your ERP or another system. Find the record by it, or load the references with the record:

```ts
await db.query.products.findFirst({
  where: { externalReferences: { system: 'erp', externalId: 'MAT-100' } },
  with: { externalReferences: true },
})
```

## Metadata

`metadata` is the JSON your own code stored, with its keys unchanged, and `null` when there is none. Filter on it with SQL:

```ts
import { sql } from 'drizzle-orm'

await db.query.orders.findMany({
  where: { RAW: ({ metadata }) => sql`${metadata} ->> 'batch' = ${batch}` },
})
```

## Translations

A record holds its text in the store's default language. `translated()` returns the record in another one, and keeps the default text where a translation is missing:

```ts
import { translated } from '@spree/server/db'

const product = await db.query.products.findFirst({ where: { id }, with: { translations: true } })

product && translated(product, 'pl').name
```

It works for every record with `translations`, custom fields included. Call it only for languages other than the default one.

If your Spree server sets `SPREE_ALWAYS_USE_TRANSLATIONS`, a product keeps its default text in `translations` too, and `product.name` may be out of date. Apply the default language first, then the other one: `translated(translated(product, 'en'), 'pl')`.

## Files

Every record that can have files has `files`, in the words of the files API:

```ts
const image = await db.query.media.findFirst({ where: { id }, with: { files: true } })
// files: [{ slot: 'attachment', filename: 'lamp.png', contentType: 'image/png', byteSize: 48213, visibility: 'public', … }]
```

`slot` says which file it is: `attachment` or `poster` of a media, `avatar` of a customer, `logo` of a seller. `FILE_SLOTS` lists them all. To load one of them, add `where: { slot: 'poster' }`.

There is no URL and no way to read the contents: get the URL from the Admin API, for example `client.products.media.list(productId)`. How Spree stores files will change in the next major version. `files` hides that, so do not query the storage tables yourself.

## What is covered

Every table of Spree's core that a script can use, 186 in all, and the relations between them:

- **Catalog:** products, variants, prices and price lists, categories, collections, option types, media, catalogs
- **Customers:** customers, addresses, companies, customer groups, consent, tax identifiers
- **Orders:** carts, orders, line items, discounts, fees, tax lines, order changes, returns, exchanges, claims, invoices, gift cards
- **Payments:** payments, refunds, payment methods, saved cards, store credits
- **Fulfillment and stock:** fulfillments, deliveries, shipping labels, delivery methods and zones, stock levels, locations, transfers and purchase orders
- **Promotions, sellers and the store:** promotions with their rules and actions, sellers with commissions and payouts, channels, markets, tax rates, staff, roles, API keys, webhooks, imports and exports

Not covered: sign-in sessions and tokens, Spree's own bookkeeping, tables kept only for upgrades, and the tables of Spree's other gems.

Some columns of covered tables are left out: credentials and tokens, gift card codes and other values that can be spent or charged with, the settings of payment methods and integrations, the payloads and answers of webhook deliveries, counters, and columns that only matter to Spree's Ruby code.

## Encrypted columns

If your app adds `encrypts` to a Spree model, the values are decrypted for you, in `varchar` and `text` columns read through a model. Set the variables your Spree server has: `ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY`, `ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY` and `ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT`. If your app still uses SHA-1 for encryption, set `SPREE_ENCRYPTION_HASH_DIGEST=SHA1`.

A value that cannot be decrypted is `null`, with one warning per column. The types do not show this: `customer.email` stays a `string` even if your app encrypts it, so check it yourself. Keys kept in `config/credentials.yml.enc` cannot be read from Node.js. A filter compares with the encrypted value, so you cannot search an encrypted column.

## Add your own tables and relations

```ts
import { createReadOnlyDb, ID_PREFIXES, prefixedId, schema, timestamps } from '@spree/server/db'
import { defineRelationsPart } from 'drizzle-orm'
import { integer, snakeCase, text } from 'drizzle-orm/pg-core'

const reviews = snakeCase.table('reviews', {
  id: prefixedId('review').primaryKey(),
  productId: prefixedId(ID_PREFIXES.product).notNull(),
  rating: integer().notNull(),
  body: text(),
  ...timestamps,
})

const relations = defineRelationsPart({ ...schema, reviews }, (r) => ({
  products: {
    reviews: r.many.reviews({ from: r.products.id, to: r.reviews.productId }),
  },
}))

const db = createReadOnlyDb({ schema: { reviews }, relations: [relations] })

await db.query.products.findFirst({ with: { reviews: true, variants: true } })
```

A key that can point at several tables uses `polymorphicId()`, with the Spree types it can point at, then your own with their ID prefixes: `subjectId: polymorphicId(['product'], { review: 'review' })`, next to `subjectType`. A column that stores a class name uses `typeName()`. Name the module your classes are in when it is not `Spree`: `typeName(['verified_review'], { module: 'Reviews' })` reads and filters `Reviews::VerifiedReview` as `verified_review`.

An extension or a provider can also store its own classes in Spree's tables, such as a promotion rule or a payment gateway. Reading gives the short name the API uses: `SpreeStripe::Gateway` is `stripe`, and `AcmePay::Gateway` is `acme_pay`. A filter takes the short name when the class is in the module Spree uses (`Spree::Promotion::Rules::FirstMonday`) or in a provider's module that starts with `Spree` (`SpreeStripe::Gateway`). For any other class, filter by the class name: `where: { type: 'AcmePay::Gateway' }`.

Your relations are added to Spree's. A name Spree already uses is refused when the connection is created.

## Use your own customers or staff table

If your app keeps its customers in a table of its own, with `Spree.customer_class` set to your class, describe the table and pass it with the name of the class. For staff and `Spree.admin_user_class`, do the same with `adminUsers`:

```ts
const users = snakeCase.table('users', {
  id: prefixedId(ID_PREFIXES.customer).primaryKey(),
  storeId: prefixedId(ID_PREFIXES.store),
  billAddressId: prefixedId(ID_PREFIXES.address),
  shipAddressId: prefixedId(ID_PREFIXES.address),
  email: varchar('email_address').notNull(),
  loyaltyTier: varchar(),
})

const employees = snakeCase.table('employees', {
  id: prefixedId(ID_PREFIXES.admin_user).primaryKey(),
  department: varchar(),
})

const db = createReadOnlyDb({
  customers: { table: users, className: 'User' },
  adminUsers: { table: employees, className: 'Employee' },
})

const order = await db.query.orders.findFirst({ where: { id }, with: { customer: true } })
order?.customer?.loyaltyTier
```

- Customers need the first four fields and staff the `id`, under these names. The columns can have other ones, as `email` does here. Add the rest as you need them.
- `className` is the class as Rails stores it in columns such as `owner_type`. It reads as `customer` or `admin_user`, like in the API. One class can be both; it then reads as `customer`, and a filter finds it under either name.
- The tables must be in the same PostgreSQL database as Spree's, with integer IDs.
- In `defineRelationsPart` and in joins, use your tables in place of Spree's: `{ ...schema, customers: users, adminUsers: employees }`.

If your accounts are in another database or service, let people [sign in through it](https://spreecommerce.org/docs/developer/how-to/custom-api-authentication) instead. Spree then creates a customer or staff account on the first login.
