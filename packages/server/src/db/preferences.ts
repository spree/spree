import type { CountryCode, CurrencyCode, LocaleCode } from '@spree/core'
import type { Column } from 'drizzle-orm'
import type { NodePgDatabase } from 'drizzle-orm/node-postgres'
import { customType, jsonb } from 'drizzle-orm/pg-core'
import { idWithPrefix, shortClassName } from './columns'
import { changeColumns } from './rows'

/** One setting, as Spree declares it with `preference`. */
export type Preference = {
  /** Without a value and a default it is `null`. */
  readonly nullable?: true
  readonly default?: unknown
  readonly list?: true
} & (
  | { readonly type: keyof Values }
  | { readonly type: 'string'; readonly values: readonly string[] }
  | { readonly type: 'id'; readonly prefix: string }
  /** A Ruby class, read by its short name; see `family` of `typeName`. */
  | { readonly type: 'className'; readonly family: string }
  | { readonly type: 'object'; readonly properties: Readonly<Record<string, keyof Values>> }
  /** Kept encrypted in another column. An old row can still hold it, so it is taken out. */
  | { readonly type: 'secret' }
)

export type Preferences = Readonly<Record<string, Preference>>

interface Values {
  string: string
  boolean: boolean
  integer: number
  /** A number or an amount of money, as a string. */
  decimal: string
  /** An amount for each currency: `{ EUR: '12.5' }`. */
  amounts: Partial<Record<string, string>>
  currency: CurrencyCode
  country: CountryCode
  locale: LocaleCode
}

type ValueOf<P> = P extends { values: readonly (infer Value)[] }
  ? Value
  : P extends { type: 'id'; prefix: infer Prefix extends string }
    ? `${Prefix}_${string}`
    : P extends { type: 'object'; properties: infer Properties }
      ? { -readonly [Name in keyof Properties]: Values[Properties[Name] & keyof Values] }
      : P extends { type: infer Type extends keyof Values }
        ? Values[Type]
        : string

/** The settings as a record has them: `{ timezone: string, … }`. */
export type PreferencesOf<Declared> = {
  -readonly [Name in keyof Declared as Declared[Name] extends { type: 'secret' } ? never : Name]:
    | (Declared[Name] extends { list: true } ? ValueOf<Declared[Name]>[] : ValueOf<Declared[Name]>)
    | (Declared[Name] extends { nullable: true } ? null : never)
}

type TypesOf<Families> = Families extends unknown ? keyof Families : never
type DeclaredFor<Families, Type> = Families extends {
  readonly [_ in Type & string]: infer Declared
}
  ? PreferencesOf<Declared>
  : never

/** The settings each `type` has. One that several families have gives the settings of each. */
export type SettingsByType<Families> = {
  [Type in TypesOf<Families>]: DeclaredFor<Families, Type>
}

/**
 * The settings of a record whose `type` says which ones it has; see `hasType`. The
 * extra key exists only in the types. It is not a symbol, which a package that uses
 * these models could not name in its own type declarations.
 */
export type PreferencesByType<ByType> = ByType[keyof ByType] & { readonly '~byType'?: ByType }

type Typed = { type: string | null; preferences: { readonly '~byType'?: unknown } }
type ByTypeOf<Row extends Typed> = NonNullable<Row['preferences']['~byType']>

/**
 * Whether a rule or a calculator is of this type. TypeScript then knows its settings:
 *
 *     if (hasType(rule, 'item_total')) rule.preferences.amountMin
 */
export function hasType<Row extends Typed, Type extends keyof ByTypeOf<Row> & string>(
  record: Row,
  type: Type,
): record is Row & { type: Type; preferences: ByTypeOf<Row>[Type] } {
  return record.type === type
}

export type Declarations = Preferences | { readonly [type: string]: Declarations }
interface Source {
  declarations: Declarations
  typeColumns: string[]
}

const sources = new WeakMap<object, Source>()

/** The settings of a record as they are stored, for a table of your own. */
export function preferences(): ReturnType<typeof untyped>
/**
 * The settings of a record: camelCase names, prefixed ids, and the default where
 * nothing is stored. `typeColumns` names the columns whose values lead to the
 * record's settings in `declarations`. Without them in the query, there are no
 * defaults.
 */
export function preferences<Data>(
  declarations: Declarations,
  ...typeColumns: string[]
): ReturnType<typeof typed<Data>>
export function preferences(declarations?: Declarations, ...typeColumns: string[]) {
  return declarations ? typed({ declarations, typeColumns }) : untyped()
}

const untyped = () => jsonb().$type<Record<string, unknown>>()

function typed<Data>(source: Source) {
  const toDriver = (value: Data) => JSON.stringify(value)
  sources.set(toDriver, source)
  // Never null once it is read, although the column allows it.
  return customType<{ data: Data }>({ dataType: () => 'jsonb', toDriver })().notNull()
}

/** What a `preferences` column was declared with. */
export const preferencesSource = (column: Column): Source | undefined =>
  sources.get(column.mapToDriverValue)

/**
 * Turns stored settings into the ones a record has, in every query. The missing
 * record of a left join reads as one with the defaults, unless a column that is never
 * null, such as its id, is selected with the settings: Drizzle's mapper does not know
 * which tables were left-joined.
 */
export function readPreferences(db: NodePgDatabase): void {
  changeColumns(db, (column, siblings) => {
    const source = preferencesSource(column)
    if (!source) return undefined

    const types = source.typeColumns.map((name) => siblings.named(name))
    // Without the type, a setting is known by its name.
    const undeclared = types.includes(undefined) ? allOf(source) : {}

    return (stored, row) => {
      if (stored === null && siblings.isMissing(row)) return null

      const declared = types.reduce<Declarations | undefined>((found, typeOf) => {
        const type = typeOf?.(row)
        return found && typeof type === 'string' && Object.hasOwn(found, type)
          ? (found as Record<string, Declarations>)[type]
          : undefined
      }, source.declarations) as Preferences | undefined

      const values = (stored ?? {}) as Record<string, unknown>
      return { ...defaultsOf(declared), ...convert(values, declared ?? undeclared) }
    }
  })
}

/** Every setting of a family: one name means the same in each of its types. */
function allOf({ declarations, typeColumns }: Source): Preferences {
  let all = [declarations]
  for (const _ of typeColumns) all = all.flatMap((byType) => Object.values(byType))
  return Object.assign({}, ...all)
}

function defaultsOf(declared: Preferences = {}) {
  const names = Object.keys(declared).filter((name) => declared[name]?.type !== 'secret')
  // A copy, so that code changing one record's list does not change the default.
  return Object.fromEntries(
    names.map((name) => [name, structuredClone(declared[name]?.default ?? null)]),
  )
}

/** The names and values of the settings a record stores. One an app added keeps its value. */
function convert(stored: Record<string, unknown>, declared: Preferences) {
  const settings: Record<string, unknown> = {}
  for (const [key, value] of Object.entries(stored)) {
    const name = key.replace(/_([a-z0-9])/g, (_, char) => char.toUpperCase())
    const preference = Object.hasOwn(declared, name) ? declared[name] : undefined
    if (preference?.type === 'secret') continue

    const isList = Array.isArray(value)
    if (!preference || isList !== (preference.list ?? false)) settings[name] = value
    else if (isList) settings[name] = value.map((item) => readValue(item, preference))
    else settings[name] = readValue(value, preference)
  }
  return settings
}

/** Text that Ruby reads as an integer; it keeps any other text as it is. */
const INTEGER = /^\s*[+-]?\d+(_\d+)*\s*$/

/** Older rows hold some numbers and booleans as text, and some amounts as numbers. */
function readValue(value: unknown, preference: Preference): unknown {
  if (value === null) return value

  switch (preference.type) {
    case 'id':
      return /^\d+$/.test(String(value)) ? idWithPrefix(preference.prefix, String(value)) : value
    case 'className':
      if (value === '') return preference.nullable ? null : value
      return shortClassName(String(value), preference.family)
    case 'decimal':
      return String(value)
    case 'integer':
      if (typeof value !== 'string') return value
      if (!value.trim()) return preference.nullable ? null : 0
      return INTEGER.test(value) ? Number(value.replaceAll('_', '')) : value
    case 'boolean':
      if (typeof value !== 'string') return value
      return value.trim() ? !/^(0|f|false|off)$/i.test(value) : preference.nullable ? null : false
    case 'amounts':
      return readAmounts(value as object)
    case 'object':
      return mapValues(value, (item, name) => {
        const type = preference.properties[name]
        return type ? readValue(item, { type }) : item
      })
    default:
      return value
  }
}

/** By upper-case currency, without the ones that have no amount, as Rails uses them. */
const readAmounts = (amounts: object) =>
  Object.fromEntries(
    Object.entries(amounts)
      .filter(([, amount]) => amount !== null && amount !== '')
      .map(([currency, amount]) => [currency.toUpperCase(), String(amount)]),
  )

const mapValues = (object: unknown, change: (value: unknown, name: string) => unknown) =>
  Object.fromEntries(
    Object.entries(object as object).map(([name, value]) => [name, change(value, name)]),
  )
