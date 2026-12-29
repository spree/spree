import { type Column, getColumns } from 'drizzle-orm'
import { drizzle } from 'drizzle-orm/node-postgres'
import { snakeCase } from 'drizzle-orm/pg-core'
import { describe, expect, it } from 'vitest'
import { polymorphicId, prefixedId, typeName } from '../src/db'
import { prefixPolymorphicIds } from '../src/db/polymorphic-ids'

const table = snakeCase.table('examples', {
  id: prefixedId('prod').primaryKey(),
  ownerType: typeName(),
  ownerId: polymorphicId(['customer']),
  subjectType: typeName({ verified_review: 'Reviews::VerifiedReview', review: 'Reviews::Entry' }),
  renamed: prefixedId('prod', 'spree_product_id'),
})
const { id, ownerType, ownerId, subjectType, renamed } = getColumns(table) as Record<string, Column>

// Encoded by Ruby's Sqids; the last is the largest integer JavaScript holds exactly.
const ENCODED = [
  [1, 'UkLWZg9DAJ'],
  [12345, 'A6das1igzR'],
  // Would hold a word on the blocklist, so Sqids encodes it a second time.
  [1111, 'oUwlrKdXja'],
  [Number.MAX_SAFE_INTEGER, 'ABARpJzdz9'],
] as const

describe('prefixedId', () => {
  it.each(ENCODED)('reads and writes %i as Ruby encodes it', (number, encoded) => {
    // The driver returns a bigint as a string.
    expect(id?.mapFromDriverValue(String(number))).toBe(`prod_${encoded}`)
    expect(id?.mapToDriverValue(`prod_${encoded}`)).toBe(number)
  })

  it.each(['cust_UkLWZg9DAJ', 'UkLWZg9DAJ', 'prod_', 'prod_!', 'prod1', '1', ''])(
    'refuses %j',
    (value) => {
      expect(() => id?.mapToDriverValue(value)).toThrow('is not a valid "prod_" id')
    },
  )

  it('takes the name of a column whose field has another name', () => {
    expect(renamed?.name).toBe('spree_product_id')
  })
})

describe('polymorphicId', () => {
  it('converts alone without a prefix, and takes an id with any prefix or none', () => {
    expect(ownerId?.mapFromDriverValue('12345')).toBe('A6das1igzR')
    expect(ownerId?.mapToDriverValue('A6das1igzR')).toBe(12345)
    expect(ownerId?.mapToDriverValue('cust_A6das1igzR')).toBe(12345)
  })
})

describe('typeName', () => {
  it.each([
    ['Spree::Variant', 'variant'],
    ['Spree::AdminUser', 'admin_user'],
    ['Spree::PurchaseOrder', 'purchase_order'],
  ])('reads and writes %s as %s', (className, name) => {
    expect(ownerType?.mapFromDriverValue(className)).toBe(name)
    expect(ownerType?.mapToDriverValue(name)).toBe(className)
  })

  it("never returns a class name, even one of an app's own", () => {
    expect(ownerType?.mapFromDriverValue('Reviews::VerifiedReview')).toBe('verified_review')
  })

  it('reads a listed class by its name, whatever the class is called', () => {
    expect(subjectType?.mapFromDriverValue('Reviews::Entry')).toBe('review')
  })

  it('writes the class an app listed for a name', () => {
    expect(subjectType?.mapToDriverValue('verified_review')).toBe('Reviews::VerifiedReview')
    expect(subjectType?.mapToDriverValue('variant')).toBe('Spree::Variant')
  })
})

it('prefixes a polymorphic id only for a listed type', () => {
  const db = drizzle.mock()
  prefixPolymorphicIds(db)
  // Drizzle's types mark the dialect as internal.
  const { dialect } = db as unknown as {
    dialect: { mapperGenerators: { rows(selected: unknown[]): (rows: unknown[]) => unknown } }
  }
  const read = dialect.mapperGenerators.rows([
    { fieldType: 'Column', field: ownerType, path: ['type'] },
    { fieldType: 'Column', field: ownerId, path: ['id'] },
  ])

  expect(
    read([
      ['Spree::Customer', 12345],
      ['Extensions::Constructor', 12345],
    ]),
  ).toEqual([
    { type: 'customer', id: 'cust_A6das1igzR' },
    { type: 'constructor', id: 'A6das1igzR' },
  ])
})
