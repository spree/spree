import { ID_PREFIXES, type SpreeType } from '@spree/core'
import type { Column } from 'drizzle-orm'
import { customType, jsonb, numeric, timestamp, varchar } from 'drizzle-orm/pg-core'
import Sqids, { defaultOptions } from 'sqids'

const sqids = new Sqids({ minLength: 10 })

// Sqids compares each id with every word of its blocklist, one at a time, which
// takes most of the time a query spends on ids. One expression finds the few ids
// that need it. Words of three letters only block shorter ids than ours.
const unchecked = new Sqids({ minLength: 10, blocklist: new Set() })
const blocked = new RegExp(
  [...defaultOptions.blocklist].filter((word) => word.length > 3).join('|'),
  'i',
)

function encode(id: string | number): string {
  const encoded = unchecked.encode([Number(id)])
  return blocked.test(encoded) ? sqids.encode([Number(id)]) : encoded
}

function decode(id: string, prefix?: string): number {
  const separator = id.indexOf('_')
  const [number] = sqids.decode(id.slice(separator + 1))
  const samePrefix = prefix === undefined || id.startsWith(`${prefix}_`)

  if (!samePrefix || number === undefined || !Number.isSafeInteger(number)) {
    throw new Error(`"${id}" is not a valid ${prefix ? `"${prefix}_" ` : ''}id`)
  }
  return number
}

/**
 * A primary or foreign key: an integer in the database, the prefixed id the API
 * shows (`prod_86Rf07xd4z`) in TypeScript. The prefix of a Spree model comes from
 * `ID_PREFIXES`. `column` names the database column when the field has another name.
 */
export const prefixedId = <Prefix extends string>(prefix: Prefix, column = '') =>
  customType<{ data: `${Prefix}_${string}`; driverData: string | number }>({
    dataType: () => 'bigint',
    toDriver: (id) => decode(id, prefix),
    fromDriver: (id) => `${prefix}_${encode(id)}`,
  })(column)

type Prefixes = Record<string, string>

const prefixesByConverter = new WeakMap<object, Prefixes>()

/**
 * The key of a polymorphic association: `viewableId`, next to `viewableType`.
 * `types` lists the Spree models it can point at, `ownPrefixes` the types an app
 * adds, with the id prefix of each. The id has its prefix when the query selects
 * the type too, and none otherwise or for a type that is not listed. A filter
 * takes both forms; filter on the type as well.
 */
export function polymorphicId(types: readonly SpreeType[], ownPrefixes: Prefixes = {}) {
  const toDriver = (id: string) => decode(id)
  const prefixes = { ...ownPrefixes }
  for (const type of types) prefixes[type] = ID_PREFIXES[type]
  prefixesByConverter.set(toDriver, prefixes)

  return customType<{ data: string; driverData: string | number }>({
    dataType: () => 'bigint',
    toDriver,
    fromDriver: encode,
  })()
}

/** Who did something: `createdById`, next to `createdByType`. */
export const ACTOR_TYPES = ['admin_user', 'api_key'] as const
export type Actor = (typeof ACTOR_TYPES)[number]

/** The prefixes a `polymorphicId` was declared with. */
export const polymorphicPrefixes = (column: Column): Prefixes | undefined =>
  prefixesByConverter.get(column.mapToDriverValue)

const typeNameConverters = new WeakSet<object>()

/**
 * A column that stores a Ruby class name, read and filtered by the short name
 * the API uses: `Spree::Variant` is `variant`. `Known` lists the names Spree
 * itself stores; an extension may store others. List in `classNames` each class
 * whose short name does not lead back to it by adding `Spree::`:
 * `typeName({ verified_review: 'Reviews::VerifiedReview' })`. A filter also takes
 * the class name itself, for a class that is not listed. `column` names the
 * database column when the field has another name.
 */
export function typeName<Known extends string>(
  classNames: { readonly [Name in Known]?: string } = {},
  column = '',
) {
  const toClass = new Map(Object.entries<string | undefined>(classNames))
  const toName = new Map([...toClass].map(([name, className]) => [className, name]))

  const toDriver = (name: string) =>
    toClass.get(name) ??
    // Only a class name starts with a capital letter.
    (/^[A-Z]/.test(name)
      ? name
      : `Spree::${name.replace(/(?:^|_)([a-z0-9])/g, (_, char) => char.toUpperCase())}`)
  typeNameConverters.add(toDriver)

  return customType<{ data: Known | (string & {}); driverData: string }>({
    dataType: () => 'varchar',
    toDriver,
    fromDriver: (className) =>
      toName.get(className) ??
      className
        .slice(className.lastIndexOf(':') + 1)
        .replace(/([A-Z]+)(?=[A-Z][a-z])|([a-z\d])(?=[A-Z])/g, '$1$2_')
        .toLowerCase(),
  })(column)
}

/** A column that stores a number for each of a few names: `{ unused: 0, used: 1 }`. */
export const integerEnum = <Name extends string>(numbers: Record<Name, number>) =>
  customType<{ data: Name; driverData: number }>({
    dataType: () => 'integer',
    toDriver: (name) => numbers[name],
    fromDriver: (number) =>
      (Object.keys(numbers) as Name[]).find((name) => numbers[name] === number) as Name,
  })()

/** Whether a column was declared with `typeName`. */
export const isTypeName = (column: Column): boolean =>
  typeNameConverters.has(column.mapToDriverValue)

/** An amount of money, as a string: `'129.9900'`. */
export const money = () => numeric({ precision: 19, scale: 4 })

export const metadata = () => jsonb().$type<Record<string, unknown>>()

/**
 * The settings of a record as Ruby stores them: an id in them is the raw number,
 * and a class has its Ruby name. A setting that Spree added after the record was
 * last saved is missing; Rails then uses its default.
 */
export const preferences = () => jsonb().$type<Record<string, unknown>>()

export const timestamps = {
  createdAt: timestamp().notNull(),
  updatedAt: timestamp().notNull(),
}

/** For a table that holds a record's text in other languages, one row for each. */
export const translationColumns = {
  locale: varchar().notNull(),
  ...timestamps,
}

export const softDelete = {
  deletedAt: timestamp(),
}

/**
 * Leaves out soft-deleted rows. Relations do this on their own; a query that
 * starts from a table with `deletedAt` returns deleted rows unless it adds this.
 */
export const notDeleted = { deletedAt: { isNull: true } } as const
