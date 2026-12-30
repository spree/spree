import { readdirSync, readFileSync } from 'node:fs'
import { join } from 'node:path'
import { describe, expect, it } from 'vitest'

// `{{name}}` is filled in by i18next, `{n}` by the bulk action bar. Writing one for the other
// leaves the marker on screen or drops the number, so translations have to use the English form.
const PLACEHOLDER = /\{\{\s*\w+\s*\}\}|\{\w+\}/g
const PLURAL_SUFFIX = /_(zero|one|two|few|many|other)$/

function flatten(node: unknown, path = '', out: Record<string, string> = {}) {
  if (typeof node === 'string') out[path] = node
  else if (node && typeof node === 'object') {
    for (const [key, value] of Object.entries(node))
      flatten(value, path ? `${path}.${key}` : key, out)
  }
  return out
}

function placeholdersByKey(messages: Record<string, string>) {
  const result = new Map<string, Set<string>>()
  for (const [key, message] of Object.entries(messages)) {
    const base = key.replace(PLURAL_SUFFIX, '')
    const found = result.get(base) ?? new Set<string>()
    for (const match of message.match(PLACEHOLDER) ?? []) found.add(match.replace(/\s/g, ''))
    result.set(base, found)
  }
  return result
}

describe.each(['dashboard-core', 'dashboard'])('%s locales', (pkg) => {
  const dir = join(__dirname, '../..', pkg, 'src/locales')
  const read = (file: string) => flatten(JSON.parse(readFileSync(join(dir, file), 'utf8')))
  const english = placeholdersByKey(read('en.json'))

  it.each(readdirSync(dir).filter((file) => file.endsWith('.json') && file !== 'en.json'))(
    '%s only uses the placeholders of the English message',
    (file) => {
      const unknown: string[] = []
      for (const [key, placeholders] of placeholdersByKey(read(file))) {
        const expected = english.get(key)
        if (!expected) continue
        for (const placeholder of placeholders) {
          if (!expected.has(placeholder)) unknown.push(`${key}: ${placeholder}`)
        }
      }
      expect(unknown).toEqual([])
    },
  )
})
