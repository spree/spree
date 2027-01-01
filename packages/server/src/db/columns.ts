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

export const idWithPrefix = (prefix: string, id: string | number) => `${prefix}_${encode(id)}`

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

/** How Rails names the classes it stores, until the database holds the short names itself. */
export interface RubyClasses<Name extends string> {
  /** The module the classes are in; `Spree` when left out. */
  module?: string
  /**
   * What each provider calls its class. The provider's own module then gives the
   * name: with the family `Gateway`, `SpreeStripe::Gateway` is `stripe`.
   */
  family?: string
  /** Whether the name has all the provider's modules, not only the last: `my_shop/payments`. */
  fullPath?: boolean
  /** The full class name for each name that does not follow the rule. */
  classes?: { readonly [Known in Name]?: string }
}

const camelize = (name: string) =>
  name.replace(/(?:^|_|(?<=\/))([a-z0-9])/g, (_, char) => char.toUpperCase()).replaceAll('/', '::')

const underscore = (name: string) =>
  name.replace(/([A-Z]+)(?=[A-Z][a-z])|([a-z\d])(?=[A-Z])/g, '$1$2_').toLowerCase()

/**
 * The short name of a Ruby class: `Spree::Variant` is `variant`. A class with the name
 * of its `family` has that of the module around it, or with `fullPath` of all of them.
 */
export function shortClassName(className: string, family?: string, fullPath = false): string {
  const modules = className.split('::')
  const leaf = modules.pop() ?? ''
  const path = fullPath ? modules.join('/') : (modules.at(-1) ?? '')
  const provider = leaf === family && path.replace(/^(Spree\/)?(Spree)?/, '')
  return underscore(provider || leaf)
}

const typeNames = new WeakMap<object, readonly string[]>()

/**
 * A column that stores a Ruby class name, read and filtered by the short name
 * the API uses: `Spree::Variant` is `variant`. `names` lists the ones Spree itself
 * stores; an app, an extension or a provider may store others, and they are read
 * by the same rule. A filter also takes the class name, for a class whose name the
 * rule does not lead to. `column` names the database column when the field has
 * another name.
 */
export function typeName<Name extends string>(
  names: readonly Name[] = [],
  { module = 'Spree', family, fullPath = false, classes = {} }: RubyClasses<Name> = {},
  column = '',
) {
  const toClass = new Map(Object.entries<string | undefined>(classes))
  const toName = new Map([...toClass].map(([name, className]) => [className, name]))

  const toDriver = (name: string) => {
    // Only a class name starts with a capital letter.
    if (/^[A-Z]/.test(name)) return name
    const isProvider = family && !(names as readonly string[]).includes(name)
    return (
      toClass.get(name) ??
      (isProvider ? `Spree${camelize(name)}::${family}` : `${module}::${camelize(name)}`)
    )
  }
  typeNames.set(toDriver, names)

  const fromDriver = (className: string) =>
    toName.get(className) ?? shortClassName(className, family, fullPath)

  return customType<{ data: Name | (string & {}); driverData: string }>({
    dataType: () => 'varchar',
    toDriver,
    fromDriver,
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

/** The names a `typeName` column was declared with; undefined for any other column. */
export const typeNamesOf = (column: Column): readonly string[] | undefined =>
  typeNames.get(column.mapToDriverValue)

/** Whether a column was declared with `typeName`. */
export const isTypeName = (column: Column): boolean => typeNamesOf(column) !== undefined

/** An amount of money, as a string: `'129.9900'`. */
export const money = () => numeric({ precision: 19, scale: 4 })

export const metadata = () => jsonb().$type<Record<string, unknown>>()

/**
 * The settings of a record as they are stored, under camelCase names. The Zod schema
 * for them, such as `storePreferences`, converts the values and fills in the defaults.
 * `secrets` names the settings that an old row can still hold as plain text; they are
 * left out.
 */
export function preferences<Data = Record<string, unknown>>(secrets: readonly string[] = []) {
  return customType<{ data: Data; driverData: unknown }>({
    dataType: () => 'jsonb',
    toDriver: (settings) => JSON.stringify(settings),
    fromDriver: (stored) =>
      Object.fromEntries(
        Object.entries(stored as object)
          .filter(([name]) => !secrets.includes(name))
          .map(([name, value]) => [
            name.replace(/_([a-z0-9])/g, (_, char) => char.toUpperCase()),
            value,
          ]),
      ) as Data,
  })()
}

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
