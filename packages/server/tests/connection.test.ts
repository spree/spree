import { type AddressInfo, createServer } from 'node:net'
import { inspect } from 'node:util'
import { defineRelationsPart } from 'drizzle-orm'
import { snakeCase, varchar } from 'drizzle-orm/pg-core'
import { describe, expect, expectTypeOf, it, vi } from 'vitest'
import {
  cartFilters,
  createReadOnlyDb,
  ID_PREFIXES,
  type OrderId,
  orderFilters,
  prefixedId,
  productFilters,
  schema,
} from '../src/db'
import { connectionConfig } from '../src/db/connection'
import { mergeRelations } from '../src/db/merge-relations'

const READ_ONLY = '-c default_transaction_read_only=on'

describe('connectionConfig', () => {
  it("uses the starter's defaults, then the variables Rails reads", () => {
    expect(connectionConfig({})).toEqual({
      host: 'localhost',
      port: 5432,
      user: 'postgres',
      database: 'spree_development',
      options: READ_ONLY,
    })
    expect(
      connectionConfig({
        DATABASE_HOST: 'db',
        DATABASE_PORT: '5433',
        DATABASE_USERNAME: 'spree',
        DATABASE_NAME: 'shop',
      }),
    ).toMatchObject({ host: 'db', port: 5433, user: 'spree', database: 'shop' })
  })

  it('prefers DATABASE_URL and keeps its password and parameters', () => {
    const { connectionString } = connectionConfig({
      DATABASE_URL: 'postgresql://spree:p%40ss@db:5432/shop?sslmode=require',
      DATABASE_HOST: 'ignored',
    })
    const url = new URL(connectionString as string)

    expect(url.password).toBe('p%40ss')
    expect(url.host).toBe('db:5432')
    expect(url.searchParams.get('sslmode')).toBe('require')
    expect(url.searchParams.get('options')).toBe(READ_ONLY)
  })

  it.each([
    ['require', 'true'],
    ['prefer', 'true'],
    ['verify-ca&sslrootcert=ca.pem', 'true'],
    ['verify-ca', null],
    ['verify-full', null],
  ])('reads sslmode=%s as Rails does', (mode, compatible) => {
    const { connectionString } = connectionConfig({
      DATABASE_URL: `postgres://db/shop?sslmode=${mode}`,
    })
    expect(new URL(connectionString as string).searchParams.get('uselibpqcompat')).toBe(compatible)
  })

  it.each([
    ['sslmode=verify-full&sslrootcert=system', 'verify-full'],
    ['sslrootcert=system', 'verify-full'],
    ['sslmode=allow', null],
  ])('turns %s, which pg cannot open, into what it means to Rails', (parameters, mode) => {
    const { connectionString } = connectionConfig({
      DATABASE_URL: `postgres://db/shop?${parameters}`,
    })
    const { searchParams } = new URL(connectionString as string)

    expect(searchParams.get('sslmode')).toBe(mode)
    expect(searchParams.has('sslrootcert')).toBe(false)
  })

  it('leaves the password out of the error for a malformed DATABASE_URL', () => {
    let error: unknown
    try {
      connectionConfig({ DATABASE_URL: 'postgres://spree:ab/cd@db:5432/shop' })
    } catch (caught) {
      error = caught
    }
    expect(error).toBeInstanceOf(Error)
    expect(inspect(error, { showHidden: true, depth: null })).not.toContain('ab/cd')
  })
})

it('fails only the query when a new connection is lost during its first check', async () => {
  // Accepts the login, then closes the connection at the first query.
  const server = createServer((socket) => {
    socket.once('data', () => {
      socket.write(Buffer.from('R\0\0\0\x08\0\0\0\0Z\0\0\0\x05I', 'latin1'))
      socket.once('data', () => socket.destroy())
    })
  })
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve))
  const { port } = server.address() as AddressInfo
  vi.stubEnv('DATABASE_URL', `postgres://spree@127.0.0.1:${port}/spree`)
  const db = createReadOnlyDb()
  vi.unstubAllEnvs()

  // Vitest reports an error event without a listener as a failure.
  await expect(db.$client.query('select 1')).rejects.toThrow('Connection terminated')
  await db.$client.end()
  server.close()
})

describe('added tables and relations', () => {
  const reviews = snakeCase.table('reviews', {
    id: prefixedId('review').primaryKey(),
    productId: prefixedId('prod').notNull(),
    body: varchar(),
  })
  const brands = snakeCase.table('brands', { id: prefixedId('brand').primaryKey() })
  const own = { ...schema, reviews, brands }
  const reviewRelations = defineRelationsPart(own, (r) => ({
    products: { reviews: r.many.reviews({ from: r.products.id, to: r.reviews.productId }) },
    reviews: { product: r.one.products({ from: r.reviews.productId, to: r.products.id }) },
  }))
  const brandRelations = defineRelationsPart(own, (r) => ({
    products: { brand: r.one.brands({ from: r.products.sellerId, to: r.brands.id }) },
  }))

  it("adds each part to Spree's relations", () => {
    const merged = mergeRelations({ reviews, brands }, [reviewRelations, brandRelations])

    expect(Object.keys(merged.products.relations)).toEqual(
      expect.arrayContaining(['variants', 'reviews', 'brand']),
    )
    expect(Object.keys(mergeRelations().products.relations)).not.toContain('reviews')
  })

  it('refuses a name that is taken and a table that is missing', () => {
    const clash = defineRelationsPart(schema, (r) => ({
      products: { variants: r.many.variants({ from: r.products.id, to: r.variants.productId }) },
    }))

    expect(() => mergeRelations({}, [clash])).toThrow(
      '"products" already has a relation named "variants"',
    )
    expect(() => mergeRelations({ products: reviews })).toThrow('already has a table')
    expect(() => mergeRelations({}, [reviewRelations])).toThrow('missing from the schema option')
  })

  it('refuses a part that was defined without the customers in use', () => {
    const users = snakeCase.table('users', {
      id: prefixedId(ID_PREFIXES.customer).primaryKey(),
      storeId: prefixedId(ID_PREFIXES.store),
      billAddressId: prefixedId(ID_PREFIXES.address),
      shipAddressId: prefixedId(ID_PREFIXES.address),
    })
    const part = (tables: typeof own) =>
      defineRelationsPart(tables, (r) => ({
        reviews: { author: r.one.customers({ from: r.reviews.productId, to: r.customers.id }) },
      }))
    const customers = { table: users, className: 'User' }
    const options = { schema: { reviews }, customers }

    expect(() => createReadOnlyDb({ ...options, relations: [part(own)] })).toThrow(
      'The relation "reviews.author" was defined with other tables',
    )
    const swapped = { ...own, customers: users } as unknown as typeof own
    expect(() => createReadOnlyDb({ ...options, relations: [part(swapped)] })).not.toThrow()

    const throughCustomers = (tables: typeof own) =>
      defineRelationsPart(tables, (r) => ({
        reviews: {
          billAddresses: r.many.addresses({
            from: r.reviews.productId.through(r.customers.id),
            to: r.addresses.id.through(r.customers.billAddressId),
          }),
        },
      }))
    expect(() => createReadOnlyDb({ ...options, relations: [throughCustomers(own)] })).toThrow(
      'The relation "reviews.billAddresses" was defined with other tables',
    )
    expect(() =>
      createReadOnlyDb({ ...options, relations: [throughCustomers(swapped)] }),
    ).not.toThrow()
  })

  it('types the merged result, and offers no way to write', () => {
    // Opens no connection until the first query.
    const db = createReadOnlyDb({
      schema: { reviews, brands },
      relations: [reviewRelations, brandRelations],
    })
    const load = (id: OrderId) =>
      db.query.orders.findFirst({ where: { id }, with: { lineItems: true } })
    // Each exported filter fits the table it is for.
    const filters = [
      ...Object.values(cartFilters).map((where) => () => db.query.carts.findMany({ where })),
      ...Object.values(orderFilters).map((where) => () => db.query.orders.findMany({ where })),
      ...Object.values(productFilters).map((where) => () => db.query.products.findMany({ where })),
    ]
    expect(filters).toHaveLength(6)
    const loadProduct = () =>
      db.query.products.findFirst({ with: { reviews: true, brand: true, variants: true } })

    type Order = NonNullable<Awaited<ReturnType<typeof load>>>
    type Product = NonNullable<Awaited<ReturnType<typeof loadProduct>>>
    expectTypeOf<Order['total']>().toEqualTypeOf<string>()
    expectTypeOf<Order['id']>().toEqualTypeOf<`or_${string}`>()
    expectTypeOf<Order['status']>().toEqualTypeOf<'draft' | 'placed' | 'canceled'>()
    expectTypeOf<Order['completedAt']>().toEqualTypeOf<Date | null>()
    expectTypeOf<Order['lineItems'][number]['quantity']>().toEqualTypeOf<number>()
    expectTypeOf<Product['reviews'][number]['body']>().toEqualTypeOf<string | null>()
    expectTypeOf<Product['brand']>().toEqualTypeOf<{ id: `brand_${string}` } | null>()
    expectTypeOf<Product['variants'][number]['sku']>().toEqualTypeOf<string>()
    expectTypeOf(db).not.toHaveProperty('insert')
    expectTypeOf(db).not.toHaveProperty('update')
    expectTypeOf(db).not.toHaveProperty('delete')
    expectTypeOf<ReturnType<typeof db.with>>().toHaveProperty('select')
    expectTypeOf<ReturnType<typeof db.with>>().not.toHaveProperty('update')
    type Transaction = Parameters<Parameters<typeof db.transaction>[0]>[0]
    expectTypeOf<Transaction>().toHaveProperty('query')
    expectTypeOf<Transaction>().not.toHaveProperty('update')
  })
})
