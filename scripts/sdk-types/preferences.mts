// The preference types the Admin and Seller SDKs export: one type per subtype
// Spree ships, a map from `type` to it, and the family's resource with
// `preferences` typed by its `type`.
//
// The map is an interface, so an extension types its own subtypes by
// declaration merging. A union with a catch-all member for unknown types would
// stop TypeScript from narrowing on `type` at all.

export interface JsonSchema {
  type?: string | string[]
  format?: string
  pattern?: string
  enum?: unknown[]
  items?: JsonSchema
  properties?: Record<string, JsonSchema>
  additionalProperties?: boolean | JsonSchema
  'x-spree-secret'?: boolean
  'x-spree-prefix'?: string
}

export interface PreferenceFamily {
  name: string
  // Nested in its owner, whose serializer types the field with `Typed<Family>`,
  // instead of serialized as rows of its own.
  nested: boolean
  // Whether sellers read and write it too.
  seller: boolean
  types: { type: string; name: string; schema: JsonSchema }[]
}

const HEADER =
  "// This file is auto-generated from Spree's preference declarations by `rake typelizer:generate`. Do not edit directly.\n"

// A generated type names these through the generated index, like any other type.
export const INDEX_EXPORT = "export type * from '../preferences'\n"

const SCHEMA_EXPORT = `/** The JSON Schema of a type's \`preferences\`, as a \`types\` endpoint lists it. */
export type { PreferenceSchema } from '@spree/sdk-core'
`

const NARROWED = `/** \`Resource\` with its \`preferences\` typed by its \`type\`, one member per entry of \`Map\`. */
type Narrowed<Resource, Map> = {
  [Type in keyof Map]: Omit<Resource, 'type' | 'preferences'> & {
    type: Type
    preferences: Map[Type]
  }
}[keyof Map]
`

// A string of one of these formats is a code from a closed list, typed with
// that list's name rather than `string`.
const CODE_LISTS = new Map([
  ['iso-country', 'CountryCode'],
  ['currency', 'CurrencyCode'],
  ['locale', 'LocaleCode'],
])

export function renderPreferences(families: PreferenceFamily[]): string {
  const resources = families.filter(({ nested }) => !nested)
  const parts = families.flatMap(familyParts)

  const body = parts.join('')
  const codeLists = [...CODE_LISTS.values()].filter((name) =>
    new RegExp(`\\b${name}\\b`).test(body),
  )
  let imports = ''
  if (codeLists.length > 0) {
    imports += `import type { ${codeLists.join(', ')} } from '@spree/sdk-core'\n`
  }
  for (const { name } of resources) imports += `import type ${name} from './generated/${name}'\n`

  if (resources.length > 0) parts.unshift(NARROWED)
  parts.unshift(SCHEMA_EXPORT)
  if (imports) parts.unshift(imports)
  return HEADER + parts.join('\n')
}

function familyParts({ name: family, nested, types }: PreferenceFamily): string[] {
  // `PromotionRule` → `promotion rule`
  const label = family.replace(/([a-z\d])([A-Z])/g, '$1 $2').toLowerCase()
  const map = `${family}PreferencesMap`

  const parts = types.map(({ type, name, schema }) => {
    const properties = Object.entries(schema.properties ?? {})
    if (properties.length === 0) {
      return `/** Settings of the \`${type}\` ${label}: none. */\nexport type ${name} = Record<string, never>\n`
    }
    const fields = properties.map(
      ([key, property]) => `${fieldComment(property)}  ${key}: ${tsType(property)}\n`,
    )
    // A type, not an interface, so it stays assignable to
    // `Record<string, unknown>`, which generic preference forms take.
    return `/** Settings of the \`${type}\` ${label}. */\nexport type ${name} = {\n${fields.join('')}}\n`
  })

  const entries = types.map(({ type, name }) => `  ${type}: ${name}\n`).join('')
  const ignore = entries
    ? ''
    : '// biome-ignore lint/suspicious/noEmptyInterface: extensions add their types by declaration merging\n'
  parts.push(`/**
 * The settings of each ${label} type Spree ships, by \`type\`. An interface,
 * so an extension types its own by declaration merging.
 */
${ignore}export interface ${map} {${entries && `\n${entries}`}}
`)

  const article = /^[aeiou]/.test(label) ? 'An' : 'A'
  parts.push(
    nested
      ? `/** ${article} ${label}, its \`preferences\` typed by its \`type\`. */
export type Typed${family} = {
  [Type in keyof ${map}]: {
    type: Type
    preferences: ${map}[Type]
  }
}[keyof ${map}]
`
      : `/** ${article} ${label} whose \`preferences\` are typed by its \`type\`. */
export type Typed${family} = Narrowed<${family}, ${map}>
`,
  )
  return parts
}

function fieldComment(property: JsonSchema): string {
  const note = fieldNote(property)
  return note ? `  /** ${note} */\n` : ''
}

function fieldNote({ format, items, ...property }: JsonSchema): string | undefined {
  if (property['x-spree-secret']) {
    return 'Masked when read (`••••1234`); send it back unchanged to keep it, `null` to clear it.'
  }
  if (items?.['x-spree-prefix']) return `Prefixed \`${items['x-spree-prefix']}_\` ids.`
  if (format === 'money') return 'An amount, as an exact decimal string.'
  if (format && !CODE_LISTS.has(format)) return `Format: \`${format}\`.`
}

function tsType(schema: JsonSchema): string {
  const types = [schema.type ?? []].flat()
  const base = baseType(
    schema,
    types.find((type) => type !== 'null'),
  )
  return types.includes('null') ? `${base} | null` : base
}

function baseType(schema: JsonSchema, type: string | undefined): string {
  if (schema.enum) {
    return schema.enum
      .filter((value) => value !== null)
      .map((value) => (typeof value === 'string' ? `'${value}'` : String(value)))
      .join(' | ')
  }

  switch (type) {
    case 'string':
      return CODE_LISTS.get(schema.format ?? '') ?? 'string'
    case 'integer':
    case 'number':
      return 'number'
    case 'boolean':
      return 'boolean'
    case 'array':
      return `Array<${schema.items ? tsType(schema.items) : 'unknown'}>`
    case 'object':
      if (schema.properties) {
        const fields = Object.entries(schema.properties).map(
          ([key, property]) => `${key}: ${tsType(property)}`,
        )
        return `{ ${fields.join('; ')} }`
      }
      return typeof schema.additionalProperties === 'object'
        ? `Record<string, ${tsType(schema.additionalProperties)}>`
        : 'Record<string, unknown>'
    default:
      return 'unknown'
  }
}
