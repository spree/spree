// The value lists `@spree/core` exports, each once as its values and its type.

export interface EnumList {
  name: string
  // The constant holding the values, e.g. `PRODUCT_STATUSES` for `ProductStatus`.
  constant: string
  closed: boolean
  description?: string
  values: string[]
}

const HEADER =
  '// This file is auto-generated from the API serializers by `rake typelizer:generate`. Do not edit directly.\n'
const LINE_WIDTH = 100

export function renderEnums(lists: EnumList[]): string {
  return HEADER + lists.map(definition).join('') + builtInStatus(lists)
}

function definition({ name, constant, closed, description, values }: EnumList): string {
  const quoted = values.map((value) => `'${value}'`)
  let list = `export const ${constant} = [${quoted.join(', ')}] as const`
  if (list.length > LINE_WIDTH) {
    list = `export const ${constant} = [\n${quoted.map((value) => `  ${value},\n`).join('')}] as const`
  }

  const member = `(typeof ${constant})[number]`
  if (closed) {
    return `\n/** Every value of \`${name}\`. */\n${list}\nexport type ${name} = ${member}\n`
  }

  let type = `export type ${name} = ${member} | (string & {})`
  if (type.length > LINE_WIDTH) type = `export type ${name} =\n  | ${member}\n  | (string & {})`
  const summary = description ?? `The built-in values of \`${name}\`. Extensions may add more.`
  return `\n/** ${summary} */\n${list}\n${type}\n`
}

// Every built-in value of every status list, so a surface that styles statuses
// can be checked for one the server added.
function builtInStatus(lists: EnumList[]): string {
  const members = lists
    .filter(({ name }) => name.endsWith('Status'))
    .map(({ constant }) => `  | (typeof ${constant})[number]\n`)
  if (members.length === 0) return ''

  return `\n/** Every built-in value of every status list above. */\nexport type BuiltInStatus =\n${members.join('')}`
}
