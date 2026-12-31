// The settings of the models in `@spree/server/db`, one file for each area of the
// package. They come from packages/server/schemas/rails.json, which a spec of
// spree_core compares with the `preference` declarations.
import type { JsonSchema } from './preferences.mts'

export interface Setting extends JsonSchema {
  default?: unknown
  'x-spree-class-family'?: string
}

type Settings = Record<string, Setting>
type ByType = Record<string, Settings>
export type RailsTables = Record<string, { model: string; preferences?: Settings | ByType }>

// The tables of each area whose model has a `preferences` column.
const AREAS: Record<string, string[]> = {
  catalog: ['spree_collection_rules', 'spree_price_rules'],
  fulfillment: ['spree_delivery_method_rules', 'spree_order_routing_rules'],
  'imports-exports': ['spree_exports', 'spree_imports'],
  payments: ['spree_payment_method_rules'],
  promotions: ['spree_calculators', 'spree_promotion_rules'],
  sellers: ['spree_commission_rules', 'spree_seller_requirements'],
  settings: ['spree_business_entities', 'spree_channels', 'spree_markets', 'spree_stores'],
}

const HEADER =
  "// This file is auto-generated from Spree's preference declarations by `pnpm generate:sdk-types`. Do not edit directly.\n"

const FORMATS: Record<string, string> = {
  currency: 'code<CurrencyCode>()',
  'iso-country': 'code<CountryCode>()',
  locale: 'code<LocaleCode>()',
  money: 'decimal()',
}

/** The contents of each file, by its path in packages/server. */
export function renderServerPreferences(tables: RailsTables): Record<string, string> {
  return Object.fromEntries(
    Object.entries(AREAS).map(([area, names]) => {
      const parts = names.map((name) => {
        const { model, preferences = {} } = tables[name]
        if (area === 'settings') return renderSettings(model, preferences as Settings)
        if (name === 'spree_calculators') return renderCalculators(preferences as never)
        return renderFamily(model, preferences as ByType)
      })
      const body = parts.join('\n')
      return [`src/${area}/schema/preferences.generated.ts`, `${HEADER}${imports(body)}\n${body}`]
    }),
  )
}

/** Imports of what the schemas use. */
function imports(body: string): string {
  const used = (names: string[]) => names.filter((name) => new RegExp(`\\b${name}[(<>]`).test(body))
  const codes = used(['CountryCode', 'CurrencyCode', 'LocaleCode'])
  const types = used([
    'amounts',
    'boolean',
    'className',
    'code',
    'decimal',
    'id',
    'integer',
    'oneOf',
    'orNull',
  ])
  return [
    codes.length && `import type { ${codes.join(', ')} } from '@spree/core'\n`,
    "import { z } from 'zod'\n",
    types.length && `import { ${types.join(', ')} } from '../../db/stored-values'\n`,
  ]
    .filter(Boolean)
    .join('')
}

function renderSettings(model: string, settings: Settings): string {
  const name = `${camel(model)}Preferences`
  return `/** The settings of a ${label(model)}. */
export const ${name} = z.object({
${fields(settings, '  ')}})

export type ${pascal(model)}Preferences = z.output<typeof ${name}>
`
}

function renderFamily(model: string, types: ByType): string {
  return `/** The settings of each ${label(model)}, by its \`type\`. */
export const ${camel(model)}Preferences = {
${members(types, '  ')}}
`
}

/** By what it calculates for first: both kinds have a `flat_rate` with settings of its own. */
function renderCalculators(owners: Record<string, ByType>): string {
  const groups = Object.entries(owners).map(
    ([owner, types]) => `  ${owner}: {\n${members(types, '    ')}  },\n`,
  )
  return `/** The settings of each calculator, by its \`calculableType\` and its \`type\`. */
export const calculatorPreferences = {
${groups.join('')}}
`
}

const members = (types: ByType, indent: string) =>
  Object.entries(types)
    .map(([type, settings]) => {
      const body = fields(settings, `${indent}  `)
      return `${indent}${type}: z.object({${body && `\n${body}${indent}`}}),\n`
    })
    .join('')

/** Without the secrets, which the column leaves out too. */
const fields = (settings: Settings, indent: string) =>
  Object.entries(settings)
    .filter(([, setting]) => !setting['x-spree-secret'])
    .map(([name, setting]) => `${indent}${camel(name)}: ${zodType(name, setting)},\n`)
    .join('')

function zodType(name: string, setting: Setting): string {
  const types = [setting.type ?? []].flat()
  const type = types.includes('array')
    ? `z.array(${valueType(name, setting.items ?? {})})`
    : valueType(name, setting)
  // One without a default that is not null either depends on the store's currency.
  const nullable = types.includes('null') || setting.default === undefined
  if (setting.enum && !nullable)
    return `oneOf(${literal(setting.enum)}, ${literal(setting.default)})`

  // Rails keeps blank text as it is, and reads any other blank value as null.
  const orNull = type === 'z.string()' ? `${type}.nullable()` : `orNull(${type})`
  return `${nullable ? orNull : type}.default(${defaultValue(setting.default ?? null)})`
}

/** Zod before 4.0.16 gives every record the same list or object, so a function makes a new one. */
function defaultValue(value: unknown): string {
  if (Array.isArray(value)) return `() => ${literal(value)}`
  return value && typeof value === 'object' ? `() => (${literal(value)})` : literal(value)
}

function valueType(name: string, schema: Setting): string {
  const type = [schema.type ?? []].flat().find((candidate) => candidate !== 'null')

  if (schema.enum) return `z.enum(${literal(schema.enum.filter((value) => value !== null))})`
  if (schema['x-spree-prefix']) return `id('${schema['x-spree-prefix']}')`
  if (schema['x-spree-class-family']) return `className('${schema['x-spree-class-family']}')`
  if (type === 'boolean' || type === 'integer') return `${type}()`
  if (type === 'string') {
    // A plain decimal has no format of its own, only a pattern.
    if (!schema.format && schema.pattern?.includes('\\d')) return 'decimal()'
    return FORMATS[schema.format ?? ''] ?? 'z.string()'
  }
  if (type === 'object' && schema.properties) {
    const properties = Object.entries(schema.properties).map(
      ([key, property]) => `${key}: ${valueType(key, property)}`,
    )
    return `z.object({ ${properties.join(', ')} })`
  }
  if (type === 'object' && (schema.additionalProperties as JsonSchema)?.format === 'money')
    return 'amounts()'

  throw new Error(`The setting ${name} has a type no reader knows: ${JSON.stringify(schema)}`)
}

function literal(value: unknown): string {
  if (typeof value === 'string') return `'${value.replace(/[\\']/g, '\\$&')}'`
  if (Array.isArray(value)) return `[${value.map(literal).join(', ')}]`
  if (value === null || typeof value !== 'object') return String(value)

  const entries = Object.entries(value).map(([key, item]) => `${key}: ${literal(item)}`)
  return entries.length ? `{ ${entries.join(', ')} }` : '{}'
}

const camel = (name: string) => name.replace(/_([a-z0-9])/g, (_, char) => char.toUpperCase())
const pascal = (name: string) => camel(`_${name}`)
const label = (model: string) => model.replaceAll('_', ' ')
