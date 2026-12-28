import { readFileSync } from 'node:fs'
import { type Column, defineRelationsPart, eq, getColumns, getTableName } from 'drizzle-orm'
import { snakeCase, varchar } from 'drizzle-orm/pg-core'
import { afterAll, beforeAll, describe, expect, it, vi } from 'vitest'
import {
  cartFilters,
  createReadOnlyDb,
  notDeleted,
  orderFilters,
  prefixedId,
  type ReadOnlyDb,
  schema,
} from '../../src/db'
import { relations } from '../../src/db/relations'
import { leftOut, renamedAssociations } from '../left-out'

// Reads the records spree/core/spec/typescript_models/build_records.rb created
// and compares each with what Rails returned for it.

type TableKey = keyof typeof schema
type Row = Record<string, unknown>

interface Expected {
  database: string
  encryption_keys: Record<string, string>
  records: {
    table: string
    attributes: Record<string, unknown>
    associations: Record<string, (string | null)[]>
  }[]
  scopes: { table: string; name: 'complete' | 'incomplete'; ids: string[] }[]
  media_of_deleted_product: `media_${string}`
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

const tableKeys = Object.keys(schema) as TableKey[]
const keyOf = (table: string) =>
  tableKeys.find((key) => getTableName(schema[key]) === table) as TableKey
const camelize = (name: string) => name.replace(/_([a-z])/g, (_, char) => char.toUpperCase())
const columnsOf = (key: TableKey) =>
  Object.entries(getColumns(schema[key]) as Record<string, Column>)

let db: ReadOnlyDb

/** A row by its id, or by its foreign keys when Rails gives it none. */
function find(key: TableKey, attributes: Row): Promise<Row | undefined> {
  const names =
    'id' in schema[key] ? ['id'] : Object.keys(attributes).filter((n) => /(_id|^locale)$/.test(n))
  const where = Object.fromEntries(
    columnsOf(key)
      .filter(([, column]) => names.includes(column.name))
      .map(([field, column]) => [field, attributes[column.name]]),
  )
  const query = db.query[key] as unknown as { findFirst(config: Row): Promise<Row | undefined> }
  const everyRelation = Object.keys(relations[key].relations).map((name) => [name, true])
  return query.findFirst({ where, with: Object.fromEntries(everyRelation) })
}

/** A value in the form Rails wrote it to the file. */
function plain(value: unknown, column: Column): unknown {
  if (value === null) return null
  if (value instanceof Date) return value.toISOString()
  if (column.getSQLType().startsWith('numeric')) {
    expect(value).toBeTypeOf('string')
    return String(value).replace(/\.?0+$/, '')
  }
  return value
}

/** What Rails wrote, in the form a column reads it. */
function railsValue(value: unknown, column: Column): unknown {
  if (value === null) return null
  if (column.getSQLType().startsWith('numeric')) return String(value).replace(/\.?0+$/, '')
  // A polymorphic key has no prefix; see `polymorphicId`.
  const isPolymorphic =
    column.getSQLType() === 'bigint' && !String(column.mapFromDriverValue(1)).includes('_')
  return isPolymorphic ? String(value).split('_')[1] : value
}

beforeAll(() => {
  Object.assign(process.env, expected.encryption_keys, { DATABASE_NAME: expected.database })
  db = createReadOnlyDb()
})

afterAll(() => db.$client.end())

describe.each(expected.records.map((record, index) => ({ ...record, index })))(
  'record $index, of $table',
  ({ table, attributes, associations }) => {
    const key = keyOf(table)

    it('has the values Rails returns', async () => {
      const row = await find(key, attributes)

      for (const [field, column] of columnsOf(key)) {
        expect(plain(row?.[field], column), field).toEqual(
          railsValue(attributes[column.name], column),
        )
      }
    })

    it('has the related records Rails returns', async () => {
      const row = await find(key, attributes)

      for (const [association, ids] of Object.entries(associations)) {
        if (leftOut[table]?.associations?.[association]) continue

        const name = renamedAssociations[`${table}.${association}`] ?? camelize(association)
        const names = Object.keys(relations[key].relations).filter(
          // A polymorphic association is one relation per target: viewableProduct.
          (relation) =>
            relation === name || (!(name in relations[key].relations) && relation.startsWith(name)),
        )
        const related = names.flatMap((relation) => row?.[relation] ?? []) as { id?: string }[]
        expect(related.map(({ id }) => id ?? null).sort(), association).toEqual(ids)
      }
    })
  },
)

it('covers every column and relation with a value in at least one record', () => {
  for (const key of tableKeys) {
    const table = getTableName(schema[key])
    const records = expected.records.filter((record) => record.table === table)
    for (const [, column] of columnsOf(key)) {
      expect(
        records.some(({ attributes }) => attributes[column.name] != null),
        `${table}.${column.name}`,
      ).toBe(true)
    }
    for (const name of Object.keys(records[0]?.associations ?? {})) {
      if (leftOut[table]?.associations?.[name] || /^(approver|canceler|created_by)$/.test(name))
        continue
      expect(
        records.some(({ associations }) => associations[name]?.length),
        `${table}.${name}`,
      ).toBe(true)
    }
  }
})

describe('filters', () => {
  it.each(expected.scopes)(
    '$name returns what the Rails scope does for $table',
    async ({ table, name, ids }) => {
      const rows =
        table === 'spree_orders'
          ? await db.query.orders.findMany({ where: orderFilters[name], columns: { id: true } })
          : await db.query.carts.findMany({ where: cartFilters[name], columns: { id: true } })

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

it('reaches the deleted target of a polymorphic association', async () => {
  const media = await db.query.media.findFirst({
    where: { id: expected.media_of_deleted_product },
    with: { viewableProduct: true, viewableVariant: true },
  })

  expect(media?.viewableProduct?.deletedAt).toBeInstanceOf(Date)
  expect(media?.viewableVariant).toBeNull()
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
    pooled.$client.options.options = undefined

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
    const { DATABASE_HOST, DATABASE_PORT, DATABASE_USERNAME, DATABASE_NAME } = process.env
    const url = new URL(`postgres://localhost/${DATABASE_NAME}`)
    if (DATABASE_HOST) url.hostname = DATABASE_HOST
    if (DATABASE_PORT) url.port = DATABASE_PORT
    url.username = DATABASE_USERNAME ?? 'postgres'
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
  // Any table Spree's models do not cover stands in for the project's.
  const stores = snakeCase.table('spree_stores', {
    id: prefixedId('store').primaryKey(),
    name: varchar(),
  })
  const added = defineRelationsPart({ ...schema, stores }, (r) => ({
    products: { store: r.one.stores({ from: r.products.storeId, to: r.stores.id }) },
    stores: { products: r.many.products({ from: r.stores.id, to: r.products.storeId }) },
  }))
  const own = createReadOnlyDb({ schema: { stores }, relations: [added] })

  const product = await own.query.products.findFirst({ with: { store: true, variants: true } })
  expect(product?.store?.name).toBe('Spree Test Store')
  expect(product?.variants.length).toBeGreaterThan(0)
  await own.$client.end()
})
