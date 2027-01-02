import { readFileSync } from 'node:fs'
import { and, type Column, defineRelationsPart, eq, getTableName, sql } from 'drizzle-orm'
import { alias, snakeCase, varchar } from 'drizzle-orm/pg-core'
import { Client } from 'pg'
import { afterAll, beforeAll, describe, expect, it, vi } from 'vitest'
import { z } from 'zod'
import {
  cartFilters,
  createReadOnlyDb,
  customFieldValue,
  ID_PREFIXES,
  notDeleted,
  orderFilters,
  prefixedId,
  type ReadOnlyDb,
  schema,
  translated,
} from '../../src/db'
import { relations } from '../../src/db/relations'
import {
  camelize,
  columnsOf,
  keyOf,
  railsTables,
  relationNames,
  type TableKey,
  tableKeys,
  tableOf,
} from '../rails'

// Reads the records spree/core/spec/typescript_models/build_records.rb created
// and compares each with what Rails returned for it.

type Row = Record<string, unknown>
type FileRow = Awaited<ReturnType<ReadOnlyDb['query']['files']['findMany']>>[number]

interface Expected {
  database: string
  encryption_keys: Record<string, string>
  records: {
    table: string
    attributes: Record<string, unknown>
    associations: Record<string, (string | null)[]>
    files: { slot: string; filename: string; content_type: string; byte_size: number }[]
  }[]
  scopes: { table: string; name: 'complete' | 'incomplete'; ids: string[] }[]
  media_of_deleted_product: `media_${string}`
  product_id: `prod_${string}`
  translations: {
    locale: string
    name: string
    slug: string
    description: string
    custom_field: string
  }[]
  custom_field_values: Record<`cf_${string}`, unknown>
  encrypted_customer: {
    id: `cust_${string}`
    order_id: `or_${string}`
    plaintext: Record<string, string>
  }
}

const path = process.env.TYPESCRIPT_MODELS_RECORDS
if (!path) {
  throw new Error('Run this suite through scripts/test/typescript-models')
}
const expected: Expected = JSON.parse(readFileSync(path, 'utf8'))

let db: ReadOnlyDb

/** A row by its id, or by what it links and whether it is deleted when Rails gives it none. */
function find(key: TableKey, attributes: Row): Promise<Row | undefined> {
  const names =
    'id' in tableOf(key)
      ? ['id']
      : Object.keys(attributes).filter((n) => /(_id|_type|_code|^locale|^deleted_at)$/.test(n))
  const where = Object.fromEntries(
    Object.entries(columnsOf(key))
      .filter(([, column]) => names.includes(column.name))
      .map(([field, column]) => {
        const value = attributes[column.name]
        if (value === null) return [field, { isNull: true }]
        return [field, column.name === 'deleted_at' ? { isNotNull: true } : value]
      }),
  )
  const query = db.query[key] as unknown as { findFirst(config: Row): Promise<Row | undefined> }
  const everyRelation = Object.keys(relations[key].relations).map((name) => [name, true])
  return query.findFirst({ where, with: Object.fromEntries(everyRelation) })
}

const isDecimal = (column: Column) => column.getSQLType().startsWith('numeric')
const withoutZeros = (value: unknown) => String(value).replace(/\.?0+$/, '')

/** A value in the form Rails wrote it to the file. */
function plain(value: unknown, column: Column): unknown {
  if (value === null) return null
  if (value instanceof Date) return value.toISOString()
  if (isDecimal(column)) {
    expect(value).toBeTypeOf('string')
    return withoutZeros(value)
  }
  return value
}

/** What Rails wrote, in the form a column reads it. */
const railsValue = (value: unknown, column: Column) =>
  value !== null && isDecimal(column) ? withoutZeros(value) : value

/** Settings, with every amount in one form: the API writes it in the decimals of its currency. */
const plainSettings = (settings: unknown): unknown =>
  JSON.parse(JSON.stringify(settings), (_, value) =>
    typeof value === 'string' && /^\d+\.\d+$/.test(value) ? withoutZeros(value) : value,
  )

/** The settings of a record, read with the schema for its type. */
function settingsOf(table: string, row: Row = {}) {
  let found = (schema as Row)[`${camelize(railsTables[table]?.model ?? '')}Preferences`]
  for (const type of [row.calculableType, row.type]) {
    if (!(found instanceof z.ZodType) && type) found = (found as Row)[type as string]
  }
  return (found as z.ZodType).parse(row.preferences ?? {})
}

beforeAll(() => {
  Object.assign(process.env, expected.encryption_keys, { DATABASE_NAME: expected.database })
  db = createReadOnlyDb()
})

afterAll(() => db.$client.end())

describe.each(expected.records.map((record, index) => ({ ...record, index })))(
  'record $index, of $table',
  ({ table, attributes, associations, files }) => {
    const key = keyOf(table)

    it('has the values Rails returns', async () => {
      const row = await find(key, attributes)

      for (const [field, column] of Object.entries(columnsOf(key))) {
        if (column.name === 'preferences') {
          const inRails = Object.entries(attributes[column.name] as Row)
          expect(row?.[field] ?? {}).not.toHaveProperty('signingPrivateKey')
          expect(plainSettings(settingsOf(table, row)), field).toEqual(
            plainSettings(
              Object.fromEntries(inRails.map(([name, value]) => [camelize(name), value])),
            ),
          )
          continue
        }
        expect(plain(row?.[field], column), field).toEqual(
          railsValue(attributes[column.name], column),
        )
      }
    })

    it('has the related records Rails returns', async () => {
      const row = await find(key, attributes)

      for (const association of railsTables[table]?.associations ?? []) {
        const names = relationNames(table, association)
        const related = names.flatMap((relation) => row?.[relation] ?? []) as { id?: string }[]
        expect(related.map(({ id }) => id ?? null).sort(), association.name).toEqual(
          names.length ? associations[association.name] : [],
        )
      }
    })

    it('has the files Rails returns', async () => {
      const row = await find(key, attributes)
      const found = (row?.files ?? []) as FileRow[]
      const slots = (schema.FILE_SLOTS as Record<string, Record<string, string>>)[
        railsTables[table]?.model ?? ''
      ] as Record<string, string>

      expect(
        new Set(
          found.map(({ slot, filename, contentType, byteSize }) => ({
            slot,
            filename,
            content_type: contentType,
            byte_size: byteSize,
          })),
        ),
      ).toEqual(new Set(files))
      for (const file of found) {
        expect(file.resourceId).toBe(attributes.id)
        expect(file.visibility).toBe(slots[file.slot])
      }
    })
  },
)

it('covers every column and relation with a value in at least one record', () => {
  const without = tableKeys.flatMap((key) => {
    const table = getTableName(tableOf(key))
    const records = expected.records.filter((record) => record.table === table)
    const columns = Object.values(columnsOf(key)).filter(
      ({ name }) => !records.some(({ attributes }) => attributes[name] != null),
    )
    const associations = (railsTables[table]?.associations ?? []).filter(
      (association) =>
        relationNames(table, association).length > 0 &&
        !records.some(({ associations }) => associations[association.name]?.length),
    )
    return [...columns, ...associations].map(({ name }) => `${table}.${name}`)
  })

  expect(without).toEqual([])
})

describe('filters', () => {
  const filters = { carts: cartFilters, orders: orderFilters }
  const select = (key: keyof typeof filters, where: Row) =>
    (db.query[key] as typeof db.query.orders).findMany({ where, columns: { id: true } })

  it.each(expected.scopes)(
    '$name returns what the Rails scope does for $table',
    async ({ table, name, ids }) => {
      const key = keyOf(table) as keyof typeof filters
      const rows = await select(key, filters[key][name])

      expect(rows.map(({ id }) => id).sort()).toEqual(ids)
    },
  )

  it('returns deleted rows from a top-level query unless notDeleted is added', async () => {
    const all = await db.query.variants.findMany()
    const kept = await db.query.variants.findMany({ where: notDeleted })

    expect(all.some(({ deletedAt }) => deletedAt)).toBe(true)
    expect(kept.length).toBeGreaterThan(0)
    expect(kept.some(({ deletedAt }) => deletedAt)).toBe(false)
  })

  it('takes prefixed ids and short type names through relations and joins', async () => {
    const image = expected.records.find(({ attributes }) => attributes.viewable_type === 'variant')
    const viewableId = image?.attributes.viewable_id as `variant_${string}`

    const [media] = await db.query.media.findMany({
      where: { viewableType: 'variant', viewableId },
    })
    expect(media?.id).toBe(image?.attributes.id)

    const lines = await db
      .select({ variantId: schema.lineItems.variantId, sku: schema.variants.sku })
      .from(schema.lineItems)
      .innerJoin(schema.variants, eq(schema.lineItems.variantId, schema.variants.id))
      .where(eq(schema.lineItems.variantId, viewableId))
    expect(lines.length).toBeGreaterThan(0)
    expect(lines.every((line) => line.variantId === viewableId && line.sku)).toBe(true)
  })
})

it('returns a polymorphic id with the prefix of its type wherever both are selected', async () => {
  const { attributes } = expected.records.find(
    ({ attributes }) => attributes.viewable_type === 'variant',
  ) as (typeof expected.records)[number]
  const id = attributes.id as `media_${string}`
  const viewableId = attributes.viewable_id as `variant_${string}`
  const { media, variants } = schema

  const nested = await db.query.variants.findFirst({
    where: { id: viewableId },
    with: { images: true },
  })
  expect(nested?.images.map((image) => image.viewableId)).toContain(viewableId)

  const file = alias(media, 'file')
  const [joined] = await db
    .select()
    .from(variants)
    .leftJoin(file, eq(file.viewableId, variants.id))
    .where(eq(file.id, id))
  expect(joined?.file?.viewableId).toBe(viewableId)

  const [renamed] = await db
    .select({ kind: media.viewableType, target: { key: media.viewableId } })
    .from(media)
    .where(eq(media.id, id))
  expect(renamed).toEqual({ kind: 'variant', target: { key: viewableId } })

  // Alone, its type is not known.
  const [alone] = await db.select({ key: media.viewableId }).from(media).where(eq(media.id, id))
  expect(alone?.key).toBe(viewableId.split('_')[1])

  const inTransaction = await db.transaction((tx) => tx.query.media.findFirst({ where: { id } }))
  expect(inTransaction?.viewableId).toBe(viewableId)
  const [missing] = await db.select().from(variants).leftJoin(file, sql`false`).limit(1)
  expect(missing?.file).toBeNull()
})

describe('custom fields', () => {
  const withDefinition = { with: { customFieldDefinition: true, translations: true } } as const

  it('gives each value the form Rails does', async () => {
    const product = await db.query.products.findFirst({
      where: { id: expected.product_id },
      with: { customFields: withDefinition },
    })
    const values = product?.customFields.map((field) => {
      const value = customFieldValue(field)
      return [field.id, field.fieldType === 'number' ? withoutZeros(value) : value]
    })
    const inRails = Object.entries(expected.custom_field_values).map(([id, value]) => [
      id,
      /^[\d.]+$/.test(String(value)) ? withoutZeros(value) : value,
    ])

    expect(new Map(values as [string, unknown][])).toEqual(new Map(inRails as [string, unknown][]))
  })

  it('finds a record by one, and loads the ones shoppers see', async () => {
    const product = await db.query.products.findFirst({
      where: {
        customFields: { value: 'Oak', customFieldDefinition: { key: 'short_text' } },
        id: expected.product_id,
      },
      with: {
        customFields: {
          where: { customFieldDefinition: { storefrontVisible: true } },
          ...withDefinition,
        },
      },
    })
    const types = product?.customFields.map((field) => field.customFieldDefinition?.fieldType)

    expect(types).toContain('short_text')
    expect(types).not.toContain('json')
  })

  it('filters on the type', async () => {
    const fields = await db.query.customFields.findMany({
      where: { fieldType: 'date_time', resourceType: 'product', resourceId: expected.product_id },
    })
    expect(fields).toMatchObject([{ fieldType: 'date_time', resourceId: expected.product_id }])
  })
})

it('finds a record by the id another system gave it', async () => {
  const reference = await db.query.externalReferences.findFirst({
    where: { resourceType: 'product', resourceId: expected.product_id },
  })
  const { system, externalId } = reference as schema.ExternalReference

  const product = await db.query.products.findFirst({
    where: { externalReferences: { system, externalId } },
  })
  expect(product?.id).toBe(expected.product_id)
})

it('filters files, and records by their files', async () => {
  const media = await db.query.media.findMany({
    where: { files: { slot: 'poster', contentType: 'image/webp' } },
    with: { files: { where: { slot: 'poster' }, columns: { filename: true, visibility: true } } },
  })
  expect(media.map(({ files }) => files)).toContainEqual([
    { filename: 'poster.webp', visibility: 'public' },
  ])

  const [file] = await db.query.files.findMany({
    where: { resourceType: 'order', visibility: { eq: 'private' } },
  })
  expect(file).toMatchObject({ slot: 'po_document', resourceId: expect.stringMatching(/^or_/) })
})

it('leaves out the thumbnails Rails makes of an image', async () => {
  const names = (await db.query.files.findMany()).map(({ filename }) => filename)

  expect(names).toContain('lamp.png')
  expect(names.filter((name) => name.startsWith('thumbnail-'))).toEqual([])
})

it('finds a record by its metadata', async () => {
  const products = await db.query.products.findMany({
    where: { RAW: ({ metadata }) => sql`${metadata} -> 'nested' -> 'list' ->> 1 = 'two'` },
  })
  expect(products.map(({ id }) => id)).toContain(expected.product_id)
})

it.each(expected.translations)(
  'gives the text Rails does in $locale',
  async ({ locale, custom_field, ...text }) => {
    const product = await db.query.products.findFirst({
      where: { id: expected.product_id },
      with: {
        translations: true,
        customFields: { where: { fieldType: 'short_text' }, with: { translations: true } },
      },
    })

    expect(product && translated(product, locale)).toMatchObject(text)
    expect(product?.customFields.map((field) => translated(field, locale).value)).toEqual([
      custom_field,
    ])
  },
)

it('reaches the deleted target of a polymorphic association', async () => {
  const media = await db.query.media.findFirst({
    where: { id: expected.media_of_deleted_product },
    with: { viewableProduct: true, viewableVariant: true },
  })

  expect(media?.viewableProduct?.deletedAt).toBeInstanceOf(Date)
  expect(media?.viewableVariant).toBeNull()
})

/** The database this suite reads, however it was configured. */
function databaseUrl(): URL {
  const { DATABASE_URL, DATABASE_HOST, DATABASE_PORT, DATABASE_USERNAME, DATABASE_NAME } =
    process.env
  if (DATABASE_URL) return new URL(DATABASE_URL)

  const url = new URL(`postgres://postgres@localhost/${DATABASE_NAME}`)
  // A parameter, because a host name cannot hold the path of a socket.
  if (DATABASE_HOST) url.searchParams.set('host', DATABASE_HOST)
  if (DATABASE_PORT) url.port = DATABASE_PORT
  if (DATABASE_USERNAME) url.username = DATABASE_USERNAME
  return url
}

it('reads the customers and staff of an app that replaced both classes', async () => {
  const customer = expected.records.find(({ table }) => table === 'spree_customers')
  const id = customer?.attributes.id as `cust_${string}`
  // The app's class and column names differ from Spree's.
  const writer = new Client(databaseUrl().toString())
  await writer.connect()
  await writer.query(`
    create table legacy_users as select id as user_no, store_id, email as email_address,
      bill_address_id, ship_address_id, 'gold'::varchar as loyalty_tier from spree_customers;
    create temporary table copied as select * from spree_addresses
      where owner_type = 'Spree::Customer' and deleted_at is null;
    update copied set id = id + 1000000, owner_type = 'User', city = 'Legacy';
    insert into spree_addresses select * from copied;
    create table legacy_staff as select id as staff_no, 'night'::varchar as shift from spree_admin_users;
    create temporary table entry as select * from spree_activities limit 1;
    update entry set id = id + 1000000, actor_type = 'Employee', kind = 'legacy',
      actor_id = (select min(id) from spree_admin_users);
    insert into spree_activities select * from entry;
  `)
  const users = snakeCase.table('legacy_users', {
    id: prefixedId(ID_PREFIXES.customer, 'user_no').primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store),
    email: varchar('email_address').notNull(),
    billAddressId: prefixedId(ID_PREFIXES.address),
    shipAddressId: prefixedId(ID_PREFIXES.address),
    loyaltyTier: varchar(),
  })
  const employees = snakeCase.table('legacy_staff', {
    id: prefixedId(ID_PREFIXES.admin_user, 'staff_no').primaryKey(),
    shift: varchar(),
  })
  const own = createReadOnlyDb({
    customers: { table: users, className: 'User' },
    adminUsers: { table: employees, className: 'Employee' },
  })

  try {
    const order = await own.query.orders.findFirst({
      where: { customer: { id, loyaltyTier: 'gold' } },
      with: { customer: { with: { addresses: true, billAddress: true } } },
    })
    expect(order?.customer).toMatchObject({ id, loyaltyTier: 'gold' })
    expect(order?.customer?.email).toBe(customer?.attributes.email)
    expect(order?.customer?.billAddress).not.toBeNull()
    // Only the ones of the app's class, under the name and the id the API shows.
    expect(order?.customer?.addresses).toEqual([
      expect.objectContaining({ city: 'Legacy', ownerType: 'customer', ownerId: id }),
    ])

    const { addresses } = schema
    const selected = await own
      .select({ ownerType: addresses.ownerType, ownerId: addresses.ownerId })
      .from(addresses)
      .where(and(eq(addresses.ownerType, 'customer'), eq(addresses.ownerId, id)))
    expect(selected).toEqual([{ ownerType: 'customer', ownerId: id }])
    const isOwned = eq(addresses.ownerType, 'customer').inlineParams()
    expect(await own.$count(addresses, isOwned)).toBe(1)
    const inCity = eq(addresses.city, 'Spree::Customer').inlineParams()
    expect(own.select().from(addresses).where(and(isOwned, inCity)).toSQL().sql).toMatch(
      /"owner_type" = 'User'\) and .*"city" = 'Spree::Customer'/,
    )
    const owned = await own.query.addresses.findFirst({
      where: { city: 'Legacy' },
      with: { ownerCustomer: true },
    })
    expect(owned?.ownerCustomer?.id).toBe(id)

    const { params } = own.query.customers.findFirst({ with: { files: true } }).toSQL()
    expect(params).toContain('User')
    expect(params).not.toContain('Spree::Customer')

    const entry = await own.query.activities.findFirst({
      where: { actorType: 'admin_user', actorAdminUser: { shift: 'night' } },
      with: { actorAdminUser: true },
    })
    expect(entry).toMatchObject({ kind: 'legacy', actorType: 'admin_user' })
    expect(entry?.actorAdminUser).toEqual({ id: entry?.actorId, shift: 'night' })

    // Another connection still reads Spree's own customers.
    const usual = await db.query.customers.findFirst({ where: { id }, with: { addresses: true } })
    expect(usual?.addresses.map(({ city }) => city)).not.toContain('Legacy')
  } finally {
    await own.$client.end()
    await writer.query(
      `delete from spree_addresses where owner_type = 'User'; drop table legacy_users;
       delete from spree_activities where actor_type = 'Employee'; drop table legacy_staff`,
    )
    await writer.end()
  }
})

describe('the connection', () => {
  const update = 'update spree_products set name = name'

  it('refuses to write', async () => {
    await expect(db.$client.query(update)).rejects.toThrow('read-only transaction')
  })

  it('refuses to write in a transaction that asks to', async () => {
    const config = { accessMode: 'read write' } as object
    const cause = { message: expect.stringContaining('read-only transaction') }

    await expect(db.transaction((tx) => tx.execute(update), config)).rejects.toMatchObject({
      cause,
    })
    await expect(db.transaction((tx) => tx.query.products.findMany())).resolves.not.toHaveLength(0)
  })

  it('refuses a connection that lost the read-only setting', async () => {
    const pooled = createReadOnlyDb()
    Object.assign(pooled.$client.options, {
      connectionString: databaseUrl().toString(),
      options: undefined,
    })

    await expect(pooled.$client.query('select 1')).rejects.toThrow('is not read-only')
    await pooled.$client.end()
  })

  it('survives the loss of an idle connection', async () => {
    const warn = vi.spyOn(console, 'warn').mockImplementation(() => {})
    const other = createReadOnlyDb({ max: 1 })
    const { rows } = await other.$client.query('select pg_backend_pid() as pid')
    await db.$client.query('select pg_terminate_backend($1)', [rows[0].pid])

    await vi.waitFor(() =>
      expect(warn).toHaveBeenCalledWith(expect.stringContaining('Lost an idle')),
    )
    await expect(other.$client.query('select 1')).resolves.toBeDefined()
    await other.$client.end()
    warn.mockRestore()
  })

  it('stays read-only when DATABASE_URL has options of its own', async () => {
    const url = databaseUrl()
    url.searchParams.set(
      'options',
      '-c default_transaction_read_only=off -c statement_timeout=5000',
    )
    vi.stubEnv('DATABASE_URL', url.toString())
    const other = createReadOnlyDb()
    vi.unstubAllEnvs()

    await expect(other.$client.query(update)).rejects.toThrow('read-only transaction')
    const { rows } = await other.$client.query('show statement_timeout')
    expect(rows).toEqual([{ statement_timeout: '5s' }])
    await other.$client.end()
  })
})

describe('encrypted values', () => {
  const { id, order_id, plaintext } = expected.encrypted_customer

  it('decrypts them in a query, a relation and a join, and warns once about the others', async () => {
    const warn = vi.spyOn(console, 'warn').mockImplementation(() => {})
    // Each connection warns once, and the one of the other tests may have.
    const db = createReadOnlyDb()
    const readable = {
      firstName: plaintext.first_name,
      lastName: plaintext.last_name,
      internalNote: plaintext.internal_note,
      // Encrypted with SHA-1, and with a key that is not set.
      phone: null,
      selectedLocale: null,
    }

    const { customers, orders } = schema
    const direct = await db.query.customers.findFirst({ where: { id } })
    const nested = await db.query.orders.findFirst({
      where: { id: order_id },
      with: { customer: true },
    })
    const [joined] = await db
      .select()
      .from(orders)
      .innerJoin(customers, eq(orders.customerId, customers.id))
      .where(eq(orders.id, order_id))

    expect(direct).toMatchObject(readable)
    expect(nested?.customer).toMatchObject(readable)
    expect(joined?.spree_customers).toMatchObject(readable)
    expect(warn.mock.calls.map(([message]) => message)).toEqual([
      expect.stringContaining('spree_customers.phone '),
      expect.stringContaining('spree_customers.selected_locale '),
    ])
    warn.mockRestore()
    await db.$client.end()
  })

  it('reads SHA-1 values when the digest is set', async () => {
    vi.stubEnv('SPREE_ENCRYPTION_HASH_DIGEST', 'SHA1')
    const sha1 = createReadOnlyDb()
    vi.unstubAllEnvs()

    const [customer] = await sha1
      .select({ phone: schema.customers.phone })
      .from(schema.customers)
      .where(eq(schema.customers.id, id))
    expect(customer).toEqual({ phone: plaintext.phone })
    await sha1.$client.end()
  })
})

it("reads a project's own table through a relation it added", async () => {
  // The table of stores, under another name, stands in for the project's.
  const shops = snakeCase.table('spree_stores', {
    id: prefixedId('store').primaryKey(),
    name: varchar(),
  })
  const added = defineRelationsPart({ ...schema, shops }, (r) => ({
    products: { shop: r.one.shops({ from: r.products.storeId, to: r.shops.id }) },
    shops: { products: r.many.products({ from: r.shops.id, to: r.products.storeId }) },
  }))
  const own = createReadOnlyDb({ schema: { shops }, relations: [added] })

  const product = await own.query.products.findFirst({ with: { shop: true, variants: true } })
  expect(product?.shop?.name).toBe('Spree Test Store')
  expect(product?.variants.length).toBeGreaterThan(0)
  await own.$client.end()
})
