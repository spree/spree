import { type Column, getColumns } from 'drizzle-orm'
import { drizzle } from 'drizzle-orm/node-postgres'
import { snakeCase } from 'drizzle-orm/pg-core'
import { describe, expect, expectTypeOf, it } from 'vitest'
import {
  calculators,
  type companies,
  exports,
  paymentMethods,
  polymorphicId,
  prefixedId,
  promotionRules,
  sellerPayouts,
  typeName,
} from '../src/db'
import { prefixPolymorphicIds } from '../src/db/polymorphic-ids'

const table = snakeCase.table('examples', {
  id: prefixedId('prod').primaryKey(),
  ownerType: typeName(),
  ownerId: polymorphicId(['customer']),
  subjectType: typeName(['verified_review', 'review'], {
    module: 'Reviews',
    classes: { review: 'Reviews::Entry' },
  }),
  renamed: prefixedId('prod', 'spree_product_id'),
  createdByType: typeName(),
  createdById: polymorphicId(['admin_user']),
})
const { id, ownerType, ownerId, subjectType, renamed, createdByType, createdById } = getColumns(
  table,
) as Record<string, Column>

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

it("takes a status an extension adds, next to Spree's own", () => {
  expectTypeOf<'escalated'>().toExtend<typeof companies.$inferSelect.status>()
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
    expect(subjectType?.mapToDriverValue('review')).toBe('Reviews::Entry')
  })

  it("names a provider after its own module, as Spree's API does", () => {
    const { type } = getColumns(paymentMethods)

    expect(type.mapFromDriverValue('SpreePaypalCheckout::Gateway')).toBe('paypal_checkout')
    expect(type.mapToDriverValue('paypal_checkout')).toBe('SpreePaypalCheckout::Gateway')
    expect(type.mapFromDriverValue('AcmePay::Gateway')).toBe('acme_pay')
    expect(type.mapFromDriverValue('Spree::Gateway')).toBe('gateway')
  })

  it('names a provider nested in several modules as Rails does for its kind', () => {
    const { type } = getColumns(paymentMethods)
    const { provider } = getColumns(sellerPayouts)

    expect(type.mapFromDriverValue('MyShop::Payments::Gateway')).toBe('my_shop/payments')
    expect(type.mapFromDriverValue('SpreeMyShop::Payments::Gateway')).toBe('my_shop/payments')
    expect(type.mapToDriverValue('my_shop/payments')).toBe('SpreeMyShop::Payments::Gateway')
    expect(type.mapFromDriverValue('Spree::Acme::Gateway')).toBe('acme')
    expect(type.mapFromDriverValue('Spree::SpreeStripe::Gateway')).toBe('stripe')
    expect(provider.mapFromDriverValue('MyShop::Payments::PayoutProvider')).toBe('payments')
  })

  it("reads and writes a rule an extension added to Spree's module", () => {
    const { type } = getColumns(promotionRules)

    expect(type.mapFromDriverValue('Spree::Promotion::Rules::FirstMonday')).toBe('first_monday')
    expect(type.mapToDriverValue('first_monday')).toBe('Spree::Promotion::Rules::FirstMonday')
  })

  it('filters by a class name as it is', () => {
    const { type } = getColumns(calculators)

    expect(type.mapToDriverValue('flat_rate')).toBe('Spree::Calculator::Shipping::FlatRate')
    expect(type.mapToDriverValue('Spree::Calculator::FlatRate')).toBe('Spree::Calculator::FlatRate')
  })
})

/** The rows a query for a type and its id returns. */
function readPolymorphic(type: Column | undefined, key: Column | undefined, rows: unknown[]) {
  const db = drizzle.mock()
  prefixPolymorphicIds(db)
  // Drizzle's types mark the dialect as internal.
  const { dialect } = db as unknown as {
    dialect: { mapperGenerators: { rows(selected: unknown[]): (rows: unknown[]) => unknown } }
  }
  const read = dialect.mapperGenerators.rows([
    { fieldType: 'Column', field: type, path: ['type'] },
    { fieldType: 'Column', field: key, path: ['id'] },
  ])
  return read(rows)
}

it('prefixes a polymorphic id only for a listed type', () => {
  expect(
    readPolymorphic(ownerType, ownerId, [
      ['Spree::Customer', 12345],
      ['Extensions::Constructor', 12345],
    ]),
  ).toEqual([
    { type: 'customer', id: 'cust_A6das1igzR' },
    { type: 'constructor', id: 'A6das1igzR' },
  ])
})

it('prefixes the id of a staff member whose class is also the customer class', () => {
  expect(
    readPolymorphic(createdByType, createdById, [
      ['Spree::AdminUser', 12345],
      ['Spree::Customer', 12345],
    ]),
  ).toEqual([
    { type: 'admin_user', id: 'adm_A6das1igzR' },
    { type: 'customer', id: 'cust_A6das1igzR' },
  ])
})

it.each([
  ['{"email_cont":"ana"}', { email_cont: 'ana' }],
  [{ email_cont: 'ana' }, { email_cont: 'ana' }],
  ['not json', null],
])('reads the filters of an export stored as %j', (stored, filters) => {
  expect(exports.searchParams.mapFromDriverValue(stored)).toEqual(filters)
})
