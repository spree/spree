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
  currency: 'currency',
  'iso-country': 'country',
  locale: 'locale',
  money: 'decimal',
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
      const reads = area === 'settings' ? 'PreferencesOf' : 'SettingsByType'
      return [
        `src/${area}/schema/preferences.generated.ts`,
        `${HEADER}import type { Declarations, ${reads} } from '../../db/preferences'\n\n${parts.join('\n')}`,
      ]
    }),
  )
}

function renderSettings(model: string, settings: Settings): string {
  const constant = `${model.toUpperCase()}_PREFERENCES`
  return `export const ${constant} = {
${fields(settings, '  ')}} as const satisfies Declarations

/** The settings of a ${label(model)}. Add your own by declaration merging. */
export interface ${pascal(model)}Preferences extends PreferencesOf<typeof ${constant}> {}
`
}

function renderFamily(model: string, types: ByType): string {
  const constant = `${model.toUpperCase()}_PREFERENCES`
  return `export const ${constant} = {
${members(types, '  ')}} as const satisfies Declarations

/** The settings of each ${label(model)}, by its \`type\`. Add your own by declaration merging. */
export interface ${pascal(model)}PreferencesMap extends SettingsByType<typeof ${constant}> {}
`
}

/** By what it calculates for first: both kinds have a `flat_rate` with settings of its own. */
function renderCalculators(owners: Record<string, ByType>): string {
  const groups = Object.entries(owners).map(
    ([owner, types]) => `  ${owner}: {\n${members(types, '    ')}  },\n`,
  )
  const constant = 'CALCULATOR_PREFERENCES'
  return `export const ${constant} = {
${groups.join('')}} as const satisfies Declarations

/** The settings of each calculator, by its \`type\`. Add your own by declaration merging. */
export interface CalculatorPreferencesMap
  extends SettingsByType<(typeof ${constant})[keyof typeof ${constant}]> {}
`
}

const members = (types: ByType, indent: string) =>
  Object.entries(types)
    .map(([type, settings]) => {
      const body = fields(settings, `${indent}  `)
      return `${indent}${type}: {${body && `\n${body}${indent}`}},\n`
    })
    .join('')

const fields = (settings: Settings, indent: string) =>
  Object.entries(settings)
    .map(([name, setting]) => `${indent}${camel(name)}: ${literal(declaration(name, setting))},\n`)
    .join('')

function declaration(name: string, setting: Setting): Record<string, unknown> {
  if (setting['x-spree-secret']) return { type: 'secret' }

  const types = [setting.type ?? []].flat()
  const list = types.includes('array')
  const type = list ? typeOf(name, setting.items ?? {}) : typeOf(name, setting)
  // One without a default that is not null either depends on the store's currency.
  const nullable = types.includes('null') || setting.default === undefined
  return {
    ...type,
    ...(list && { list }),
    ...(nullable && { nullable }),
    ...(setting.default !== undefined && { default: setting.default }),
  }
}

function typeOf(name: string, schema: Setting): Record<string, unknown> {
  const type = [schema.type ?? []].flat().find((candidate) => candidate !== 'null')

  if (schema.enum) return { type: 'string', values: schema.enum.filter((value) => value !== null) }
  if (schema['x-spree-prefix']) return { type: 'id', prefix: schema['x-spree-prefix'] }
  if (schema['x-spree-class-family'])
    return { type: 'className', family: schema['x-spree-class-family'] }
  if (type === 'boolean' || type === 'integer') return { type }
  if (type === 'string') {
    // A plain decimal has no format of its own, only a pattern.
    if (!schema.format && schema.pattern?.includes('\\d')) return { type: 'decimal' }
    return { type: FORMATS[schema.format ?? ''] ?? 'string' }
  }
  if (type === 'object' && schema.properties) {
    const properties = Object.entries(schema.properties).map(([key, property]) => [
      key,
      typeOf(key, property).type,
    ])
    return { type, properties: Object.fromEntries(properties) }
  }
  if (type === 'object' && (schema.additionalProperties as JsonSchema)?.format === 'money')
    return { type: 'amounts' }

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
