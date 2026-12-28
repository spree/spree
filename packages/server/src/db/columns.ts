import { customType, jsonb, numeric, timestamp } from 'drizzle-orm/pg-core'
import Sqids from 'sqids'

const sqids = new Sqids({ minLength: 10 })

const encode = (id: string | number) => sqids.encode([Number(id)])

function decode(id: string, prefix?: string): number {
  const separator = id.indexOf('_')
  const [number] = sqids.decode(id.slice(separator + 1))
  const samePrefix = prefix === undefined || id.slice(0, separator) === prefix

  if (!samePrefix || number === undefined || !Number.isSafeInteger(number)) {
    throw new Error(`"${id}" is not a valid ${prefix ? `"${prefix}_" ` : ''}id`)
  }
  return number
}

/**
 * A primary or foreign key: an integer in the database, the prefixed id the API
 * shows (`prod_86Rf07xd4z`) in TypeScript. `column` names the database column when
 * the field has another name.
 */
export const prefixedId = <Prefix extends string>(prefix: Prefix, column = '') =>
  customType<{ data: `${Prefix}_${string}`; driverData: string | number }>({
    dataType: () => 'bigint',
    toDriver: (id) => decode(id, prefix),
    fromDriver: (id) => `${prefix}_${encode(id)}`,
  })(column)

/**
 * The key of a polymorphic association. The prefix depends on the type column
 * next to it, which a column cannot see, so it reads as the encoded id without
 * one. A filter takes the whole prefixed id; filter on the type column as well.
 */
export const polymorphicId = customType<{ data: string; driverData: string | number }>({
  dataType: () => 'bigint',
  toDriver: (id) => decode(id),
  fromDriver: encode,
})

/**
 * A column that stores a Ruby class name, read and filtered by the short name
 * the API uses: `Spree::Variant` is `variant`. `Known` lists the names Spree
 * itself stores; an extension may store others. A filter turns the name back into
 * `Spree::Variant`, so list each class outside `Spree` in `classNames`:
 * `typeName({ verified_review: 'Reviews::VerifiedReview' })`.
 */
export const typeName = <Known extends string>(classNames: Record<string, string> = {}) =>
  customType<{ data: Known | (string & {}); driverData: string }>({
    dataType: () => 'varchar',
    toDriver: (name) =>
      classNames[name] ??
      `Spree::${name.replace(/(?:^|_)([a-z0-9])/g, (_, char) => char.toUpperCase())}`,
    fromDriver: (className) =>
      className
        .slice(className.lastIndexOf(':') + 1)
        .replace(/([A-Z]+)(?=[A-Z][a-z])|([a-z\d])(?=[A-Z])/g, '$1$2_')
        .toLowerCase(),
  })()

/** An amount of money, as a string: `'129.9900'`. */
export const money = () => numeric({ precision: 19, scale: 4 })

export const metadata = () => jsonb().$type<Record<string, unknown>>()

export const timestamps = {
  createdAt: timestamp().notNull(),
  updatedAt: timestamp().notNull(),
}

export const softDelete = {
  deletedAt: timestamp(),
}

/**
 * Leaves out soft-deleted rows. Relations do this on their own; a query that
 * starts from a table with `deletedAt` returns deleted rows unless it adds this.
 */
export const notDeleted = { deletedAt: { isNull: true } } as const
